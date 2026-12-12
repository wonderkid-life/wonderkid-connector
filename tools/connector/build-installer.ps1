param([string]$ServerOrigin = '', [string]$BuildName = ('build-' + (Get-Date -Format 'yyyyMMdd-HHmmss')), [switch]$PublicRelease, [string]$ReleaseId = '')
$ErrorActionPreference = 'Stop'
if ($BuildName -notmatch '^[a-zA-Z0-9_-]+$') { throw 'BuildName must be a simple unique name' }
$project = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$buildRoot = Join-Path $project ('artifacts/connector/' + $BuildName)
if (Test-Path -LiteralPath $buildRoot) { throw 'Refusing to overwrite an existing build' }
$lock = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'runtime.lock.json') -Raw | ConvertFrom-Json
$compiler = Join-Path $project ('.local/connector-build-tools/inno-' + $lock.inno.version + '/ISCC.exe')
$node = Join-Path $project ('.local/connector-build-tools/official-node-' + $lock.node.version + '/node-' + $lock.node.version + '-win-x64/node.exe')
if (-not (Test-Path -LiteralPath $compiler) -or -not (Test-Path -LiteralPath $node)) { throw 'Run tools/connector/prepare-toolchain.ps1 first' }
$packageArgs = @((Join-Path $PSScriptRoot 'build-package.mjs'),'--output',(Join-Path $buildRoot 'package'),'--node-runtime',$node)
if ($ServerOrigin) { $packageArgs += @('--server-origin',$ServerOrigin) }
if ($ReleaseId) { $packageArgs += @('--release-id',$ReleaseId) }
if ($PublicRelease) {
  if ($ServerOrigin -ne 'https://wonderkid.life') { throw 'Public release requires the reviewed canonical origin' }
  $packageArgs += '--public-release'
}
& $node @packageArgs
if ($LASTEXITCODE -ne 0) { throw 'Connector package verification failed' }
& $compiler '/Qp' ('/DStageRoot=' + (Join-Path $buildRoot 'package')) ('/DOutputRoot=' + $buildRoot) (Join-Path $project 'installer/Wonderkid.iss')
if ($LASTEXITCODE -ne 0) { throw 'Installer compilation failed' }
$exe = Join-Path $buildRoot 'WonderkidSetup.exe'
Get-FileHash -LiteralPath $exe -Algorithm SHA256
Write-Output 'Unsigned preview artifact. Publication still requires independent extraction, source/privacy/Defender and installer acceptance; this command does not publish.'
