#requires -Version 5.1
param(
  [Parameter(Mandatory=$true)][string]$Plan,
  [Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{64}$')][string]$PlanSha256,
  [Parameter(Mandatory=$true)][string]$Approval,
  [Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{64}$')][string]$ApprovalSha256,
  [switch]$ExecuteReviewedSmoke
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if(-not $ExecuteReviewedSmoke){throw 'Execution requires the explicit reviewed-smoke switch and root scan approval.'}
$project=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..')).TrimEnd('\')
$tool=Join-Path $PSScriptRoot 'inno-smoke.mjs'
$preflightText=& node $tool preflight --plan $Plan --plan-sha256 $PlanSha256 --approval $Approval --approval-sha256 $ApprovalSha256
if($LASTEXITCODE-ne 0){throw 'Smoke preflight failed.'}
$preflight=($preflightText-join "`n")|ConvertFrom-Json
$work=[IO.Path]::GetFullPath($preflight.workspace)
$exe=[IO.Path]::GetFullPath($preflight.smokeInstaller)
if(-not $work.StartsWith($project+'\artifacts\connector\',[StringComparison]::OrdinalIgnoreCase)){throw 'Unowned smoke workspace.'}
$execution=Join-Path $work 'execution.json'
if(Test-Path -LiteralPath $execution){throw 'Refusing to overwrite a previous execution.'}
function Snapshot {
  $registrations=@()
  foreach($root in @('HKCU:\Software\Classes\wonderkid','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{451A299B-0D7A-4A61-A8C4-8434A3BA0301}_is1','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{3E2D25C1-5D16-4CEE-9271-F4604FB264E5}_is1')){
    if(Test-Path -LiteralPath $root){
      $keys=@(Get-Item -LiteralPath $root)+@(Get-ChildItem -LiteralPath $root -Recurse|Sort-Object Name)
      foreach($key in $keys){$values=@();foreach($name in @($key.GetValueNames()|Sort-Object)){$values+=@{name=$name;value=$key.GetValue($name);kind=[string]$key.GetValueKind($name)}};$registrations+=@{path=$key.Name;values=$values}}
    }else{$registrations+=@{path=$root;missing=$true}}
  }
  $run=Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name WonderkidConnector -ErrorAction SilentlyContinue
  $startup=$null;if($run){$startup=$run.WonderkidConnector}
  $shortcuts=@()
  foreach($file in @((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Wonderkid Connector.lnk'),(Join-Path ([Environment]::GetFolderPath('Programs')) 'Wonderkid\Wonderkid Connector.lnk'))){
    if(Test-Path -LiteralPath $file){$shortcuts+=@{path=$file;sha256=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()}}else{$shortcuts+=@{path=$file;missing=$true}}
  }
  return @{registry=(@{registrations=$registrations;startup=$startup}|ConvertTo-Json -Depth 12 -Compress);shortcuts=($shortcuts|ConvertTo-Json -Depth 4 -Compress)}
}
$before=Snapshot
$results=@()
$installerLaunched=$false
function AssertSmokeTarget([string]$Workspace,[string]$Target){
  $workspaceFull=[IO.Path]::GetFullPath($Workspace).TrimEnd('\')
  $targetFull=[IO.Path]::GetFullPath($Target).TrimEnd('\')
  if(-not [IO.Path]::GetDirectoryName($targetFull).Equals($workspaceFull,[StringComparison]::OrdinalIgnoreCase)){throw 'Smoke target is not an exact scenario child.'}
  $cursor=$targetFull
  while($cursor){
    $item=Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
    if(-not$item.PSIsContainer -or ($item.Attributes-band[IO.FileAttributes]::ReparsePoint)-ne 0){throw 'Smoke target or ancestor is not a physical directory.'}
    if(-not[IO.Path]::GetFullPath($item.FullName).TrimEnd('\').Equals($cursor.TrimEnd('\'),[StringComparison]::OrdinalIgnoreCase)){throw 'Smoke directory identity differs.'}
    $parent=[IO.Path]::GetDirectoryName($cursor.TrimEnd('\'))
    if($parent-eq$cursor){break};$cursor=$parent
  }
}
function TestOwnedChildIdentity($Parent,$Candidate,$CimRow){
  if($Parent.process.HasExited -or $Candidate.HasExited){return $false}
  if($Parent.process.StartTime.ToUniversalTime().Ticks-ne$Parent.startedTicks){return $false}
  $ticks=$Candidate.StartTime.ToUniversalTime().Ticks
  return ($Candidate.Id-eq[int]$CimRow.ProcessId -and $Parent.process.Id-eq[int]$CimRow.ParentProcessId -and
    [Math]::Abs($ticks-$CimRow.CreationDate.ToUniversalTime().Ticks)-lt[TimeSpan]::TicksPerMillisecond -and $ticks-ge$Parent.startedTicks)
}
function TrackOwnedProcesses($Owned){
  $snapshot=@(Get-CimInstance Win32_Process -ErrorAction Stop)
  $changed=$true
  while($changed){
    $changed=$false
    foreach($row in $snapshot){
      $key=[string]$row.ProcessId;$parentKey=[string]$row.ParentProcessId
      if($Owned.ContainsKey($key)-or-not$Owned.ContainsKey($parentKey)){continue}
      $parent=$Owned[$parentKey];$candidate=$null
      try{
        $candidate=[Diagnostics.Process]::GetProcessById([int]$row.ProcessId)
        # Retain the real process handle before validating CIM's potentially
        # stale PID/parent snapshot. Never stop a process by a bare PID.
        [void]$candidate.Handle
        if(-not(TestOwnedChildIdentity $parent $candidate $row)){$candidate.Dispose();continue}
        $Owned[$key]=@{process=$candidate;startedTicks=$candidate.StartTime.ToUniversalTime().Ticks}
        $changed=$true
      }catch{if($candidate){$candidate.Dispose()}}
    }
  }
}
function StopOwnedProcessTree($Owned){
  try{TrackOwnedProcesses $Owned}catch{}
  $failures=@()
  foreach($entry in @($Owned.Values|Sort-Object startedTicks -Descending)){
    try{
      $ownedProcess=$entry.process
      if($ownedProcess.HasExited){continue}
      if($ownedProcess.StartTime.ToUniversalTime().Ticks-ne$entry.startedTicks){$failures+=$ownedProcess.Id;continue}
      # Process.Kill uses the retained Process handle; no taskkill, name sweep
      # or Stop-Process -Id can target a subsequently reused PID.
      $ownedProcess.Kill()
      if(-not$ownedProcess.WaitForExit(5000)){$failures+=$ownedProcess.Id}
    }catch{$failures+=$entry.process.Id}
  }
  return ,$failures
}
try{
  foreach($case in $preflight.plan.scenarios){
    if((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()-cne$preflight.plan.smokeInstaller.sha256){throw 'Smoke EXE changed after scan.'}
    $target=[IO.Path]::GetFullPath((Join-Path $work $case.name))
    if(-not $target.StartsWith($work+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Smoke target escaped workspace.'}
    $components='core'
    $setupType='compact'
    $log=Join-Path $work ($case.name+'.log')
    $arguments=@('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/SP-',('/TYPE='+$setupType),('/COMPONENTS='+$components),('/DIR="'+$target+'"'),('/LOG="'+$log+'"'))
    # Recheck immediately before launch, including all ancestors. Prefix-only
    # checks cannot reject an existing scenario replaced by a junction.
    AssertSmokeTarget $work $target
    $process=Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory $work -WindowStyle Hidden -PassThru
    $installerLaunched=$true
    [void]$process.Handle
    $owned=@{};$owned[[string]$process.Id]=@{process=$process;startedTicks=$process.StartTime.ToUniversalTime().Ticks}
    try{
      $deadline=[DateTime]::UtcNow.AddSeconds(180)
      while(-not$process.HasExited){
        TrackOwnedProcesses $owned
        if([DateTime]::UtcNow-ge$deadline){throw 'Isolated smoke installer exceeded its time limit.'}
        [void]$process.WaitForExit(1000)
      }
      $process.WaitForExit()
      $results+=@{name=$case.name;exitCode=$process.ExitCode;log=$case.name+'.log'}
      if($process.ExitCode-ne$case.exitCode){throw ('Unexpected installer result: '+$case.name)}
    }finally{
      $cleanupFailures=StopOwnedProcessTree $owned
      foreach($entry in $owned.Values){$entry.process.Dispose()}
      if($cleanupFailures.Count){throw ('Owned smoke processes could not be safely stopped: '+($cleanupFailures-join ','))}
    }
  }
}finally{
  $after=Snapshot
  $report=@{schemaVersion=1;planSha256=$PlanSha256;approvalSha256=$ApprovalSha256;smokeInstallerSha256=$preflight.plan.smokeInstaller.sha256;smokeInstallerExecuted=$installerLaunched;productionInstallerExecuted=$false;registryUnchanged=($before.registry-ceq$after.registry);shortcutsUnchanged=($before.shortcuts-ceq$after.shortcuts);cases=$results;observationScope='Wonderkid protocol subtree, production/smoke uninstall subtrees, Wonderkid startup value and named user shortcuts only.'}
  [IO.File]::WriteAllText($execution,($report|ConvertTo-Json -Depth 8),(New-Object Text.UTF8Encoding($false)))
}
if(-not $report.registryUnchanged -or -not $report.shortcutsUnchanged){throw 'Smoke isolation observation changed.'}
& node $tool verify --plan $Plan --plan-sha256 $PlanSha256 --approval $Approval --approval-sha256 $ApprovalSha256
if($LASTEXITCODE-ne 0){throw 'Post-install smoke verification failed.'}
