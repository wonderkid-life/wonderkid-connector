#requires -version 5.1
# Prepare a clean Connector source checkout for tools/connector/build-installer.ps1.
# All downloads are public and pinned.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if (-not [Environment]::Is64BitOperatingSystem -or $env:OS -ne 'Windows_NT') { throw 'A 64-bit Windows build host is required.' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$project = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$buildRoot = Join-Path $project '.local/connector-build-tools'
$runtime = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'runtime.lock.json') -Raw | ConvertFrom-Json
$extractor = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'extractor.lock.json') -Raw | ConvertFrom-Json
$pillow = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'ui-runtime.lock.json') -Raw | ConvertFrom-Json).pillow
$native = Get-Content -LiteralPath (Join-Path $project 'tools/native-highlight-runtime.lock.json') -Raw | ConvertFrom-Json
$inputs = Get-Content -LiteralPath (Join-Path $project 'installer/distribution-inputs.lock.json') -Raw | ConvertFrom-Json
$dependencyPath = Join-Path $project 'installer/dependency-provenance.json'

function Assert-LocalPath([string]$Path) {
    $full = [IO.Path]::GetFullPath($Path)
    if (-not $full.StartsWith($project + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "Path outside checkout: $Path" }
    for ($cursor = $full; $cursor.Length -ge $project.Length; $cursor = [IO.Path]::GetDirectoryName($cursor)) {
        if ((Test-Path -LiteralPath $cursor) -and ((Get-Item -Force -LiteralPath $cursor).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Redirected build path: $cursor" }
    }
}
function Assert-Hash([string]$Path, [string]$Expected) {
    if ($Expected -notmatch '^[a-f0-9]{64}$' -or (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Expected) { throw "SHA-256 mismatch: $Path" }
}
function Assert-Signer([string]$Path, [string]$Name) {
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike ('*' + $Name + '*')) { throw "Unexpected Authenticode signature: $Path" }
}
function Get-PinnedDownload([string]$Url, [string]$Sha256, [string]$Path) {
    Assert-LocalPath $Path
    if (-not (Test-Path -LiteralPath $Path)) {
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path)) | Out-Null
        $partial = Join-Path $work ([Guid]::NewGuid().ToString('N') + '.download')
        Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $partial -TimeoutSec 300
        Assert-Hash $partial $Sha256
        [IO.File]::Move($partial, $Path)
    }
    Assert-Hash $Path $Sha256
    return $Path
}
function Copy-PinnedFile([string]$Source, [string]$Target, [string]$Sha256) {
    Assert-LocalPath $Target
    if (-not (Test-Path -LiteralPath $Target)) {
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Target)) | Out-Null
        $pending = Join-Path $work ([Guid]::NewGuid().ToString('N') + '.file')
        [IO.File]::Copy($Source, $pending)
        Assert-Hash $pending $Sha256
        [IO.File]::Move($pending, $Target)
    }
    Assert-Hash $Target $Sha256
}
function Copy-ZipMember($Zip, [string]$Member, [string]$Target, [string]$Sha256) {
    Assert-LocalPath $Target
    if (-not (Test-Path -LiteralPath $Target)) {
        $entry = $Zip.GetEntry($Member)
        if (-not $entry) { throw "Missing pinned archive member: $Member" }
        $pending = Join-Path $work ([Guid]::NewGuid().ToString('N') + '.member')
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $pending)
        Assert-Hash $pending $Sha256
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Target)) | Out-Null
        [IO.File]::Move($pending, $Target)
    }
    Assert-Hash $Target $Sha256
}

Assert-LocalPath $buildRoot
[IO.Directory]::CreateDirectory($buildRoot) | Out-Null
$mutexPath = Join-Path $buildRoot 'prepare.lock'
Assert-LocalPath $mutexPath
$mutex = [IO.File]::Open($mutexPath, 'OpenOrCreate', 'ReadWrite', 'None')
$work = Join-Path $buildRoot ('prepare-' + [Guid]::NewGuid().ToString('N'))
try {
    [IO.Directory]::CreateDirectory($work) | Out-Null
    # Verify the deterministic C# toolchain before staging any application files.
    $pinnedMetadata = $inputs.files | Where-Object path -eq 'dependency-provenance.json'
    Assert-Hash $dependencyPath $pinnedMetadata.sha256
    $executableBuilder = Join-Path $PSScriptRoot 'Build-ConnectorExecutables.ps1'
    $builderPin = $inputs.buildInputs | Where-Object path -eq 'tools/connector/Build-ConnectorExecutables.ps1'
    Assert-Hash $executableBuilder $builderPin.sha256
    $dependencies = Get-Content -LiteralPath $dependencyPath -Raw | ConvertFrom-Json
    $compiler = $dependencies.buildTools | Where-Object id -eq 'windows-csharp-compiler'
    $compilerPin = $inputs.buildTools | Where-Object { $_.producers -contains 'csc-launcher' -and $_.producers -contains 'csc-credential' }
    $toolCache = Join-Path $project '.local/connector-exe-toolchain'
    $cachedCompiler = Join-Path $project $compilerPin.path
    Assert-LocalPath $toolCache
    Assert-LocalPath $cachedCompiler
    $prepared = (& $executableBuilder -PrepareOnly -ToolCache $toolCache) | ConvertFrom-Json
    if ($prepared.schemaVersion -ne 1 -or $compiler.sha256 -cne $compilerPin.sha256 -or $compiler.sha256 -cne $prepared.compilerSha256 -or
        @($compiler.archives).Count -ne 2 -or @($prepared.archives).Count -ne 2 -or
        @($compiler.referenceInputs).Count -ne 6 -or @($prepared.references).Count -ne 6) { throw 'Unexpected C# compiler inputs' }
    Assert-Hash $cachedCompiler $compiler.sha256
    for ($i = 0; $i -lt 2; $i++) {
        $archive = $compiler.archives[$i]
        $actual = $prepared.archives[$i]
        if ($actual.id -cne $archive.id -or $actual.version -cne $archive.version -or $actual.sha256 -cne $archive.sha256) {
            throw 'C# toolchain archive mismatch.'
        }
    }
    for ($i = 0; $i -lt 6; $i++) {
        $reference = $compiler.referenceInputs[$i]
        $actual = $prepared.references[$i]
        if ($actual.name -cne $reference.name -or $actual.sha256 -cne $reference.sha256) {
            throw 'C# reference assembly mismatch.'
        }
    }

    $nodeFolder = 'node-' + $runtime.node.version + '-win-x64'
    $nodeDirectory = Join-Path $buildRoot ('official-node-' + $runtime.node.version + '/' + $nodeFolder)
    $nodeArchive = Get-PinnedDownload $runtime.node.url $runtime.node.sha256 (Join-Path $buildRoot ($nodeFolder + '.zip'))
    $nodeZip = [IO.Compression.ZipFile]::OpenRead($nodeArchive)
    try {
        $nodeExe = Join-Path $nodeDirectory 'node.exe'
        Copy-ZipMember $nodeZip ($nodeFolder + '/node.exe') $nodeExe $runtime.node.executableSha256
        $license = $inputs.files | Where-Object path -eq 'runtime/node/LICENSE'
        Copy-ZipMember $nodeZip ($nodeFolder + '/LICENSE') (Join-Path $nodeDirectory 'LICENSE') $license.sha256
    } finally { $nodeZip.Dispose() }
    Assert-Signer $nodeExe $runtime.node.signer

    $innoExe = Get-PinnedDownload $runtime.inno.url $runtime.inno.sha256 (Join-Path $buildRoot ('innosetup-' + $runtime.inno.version + '-x64.exe'))
    Assert-Signer $innoExe $runtime.inno.signer
    $innoDirectory = Join-Path $buildRoot ('inno-' + $runtime.inno.version)
    $iscc = Join-Path $innoDirectory 'ISCC.exe'
    Assert-LocalPath $iscc
    $compilerPin = ($inputs.buildTools | Where-Object { $_.producers -contains 'inno-installer' }).sha256
    if (-not (Test-Path -LiteralPath $innoDirectory)) {
        $portable = Join-Path $work 'inno'
        $setup = Start-Process -FilePath $innoExe -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/CURRENTUSER','/PORTABLE=1',('/DIR="' + $portable + '"')) -WindowStyle Hidden -Wait -PassThru
        if ($setup.ExitCode -ne 0) { throw "Portable Inno compiler installation failed ($($setup.ExitCode))." }
        Assert-Hash (Join-Path $portable 'ISCC.exe') $compilerPin
        [IO.Directory]::Move($portable, $innoDirectory)
    }
    Assert-Hash $iscc $compilerPin

    $unpackerRoot = Join-Path $buildRoot ('innounp-' + $extractor.version)
    $unpackerArchive = Get-PinnedDownload $extractor.url $extractor.sha256 (Join-Path $unpackerRoot 'innounp-2.zip')
    $unpacker = Join-Path $unpackerRoot 'extracted/innounp.exe'
    $unpackerZip = [IO.Compression.ZipFile]::OpenRead($unpackerArchive)
    try { Copy-ZipMember $unpackerZip 'innounp.exe' $unpacker $extractor.executableSha256 } finally { $unpackerZip.Dispose() }
    # The source tree carries the frozen base manifest. Materialize its exact members
    # from the upstream archives, preserving the checkout's tracked manifest bytes.
    $pythonArchive = Get-PinnedDownload $native.python.url $native.python.sha256 (Join-Path $buildRoot $native.python.filename)
    $pillowArchive = Get-PinnedDownload $pillow.url $pillow.sha256 (Join-Path $project $pillow.sourcePath)
    $runtimeRoot = Join-Path $project 'runtime/python'
    $manifest = Get-Content -LiteralPath (Join-Path $runtimeRoot 'runtime.json') -Raw | ConvertFrom-Json
    Assert-Hash (Join-Path $project 'tools/native-highlight-runtime.lock.json') $manifest.lockSha256
    if ($native.schemaVersion -ne 4 -or $manifest.schemaVersion -ne 4) { throw 'Unsupported embedded Python runtime schema' }
    $pythonZip = [IO.Compression.ZipFile]::OpenRead($pythonArchive)
    try {
        $wheel = [IO.Compression.ZipFile]::OpenRead($pillowArchive)
        try {
            foreach ($file in $manifest.files.PSObject.Properties) {
                $name = $file.Name
                if ([IO.Path]::IsPathRooted($name) -or $name -match '(\\|:|(^|/)\.\.?(/|$))') { throw "Invalid runtime member: $name" }
                $target = Join-Path $runtimeRoot $name
                if ($name -eq 'python312._pth') {
                    $lines = @('python312.zip','.','ui-packages','../../tools','import site','')
                    $pythonPath = Join-Path $work 'python312._pth'
                    [IO.File]::WriteAllText($pythonPath, ($lines -join [char]10), [Text.Encoding]::ASCII)
                    Copy-PinnedFile $pythonPath $target $file.Value
                } elseif ($name.StartsWith('ui-packages/')) { Copy-ZipMember $wheel $name.Substring(12) $target $file.Value }
                else { Copy-ZipMember $pythonZip $name $target $file.Value }
            }
        } finally { $wheel.Dispose() }
    } finally { $pythonZip.Dispose() }
    Write-Output 'Verified Connector build tools, embedded Python and Pillow are ready.'
} finally {
    try {
        if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($work)) -eq $buildRoot -and (Test-Path -LiteralPath $work)) {
            Assert-LocalPath $work
            Remove-Item -LiteralPath $work -Recurse -Force
        }
    } finally { $mutex.Dispose() }
}
