#requires -version 5.1
# Build the two Windows executables without running the installer or Connector.
[CmdletBinding(DefaultParameterSetName='Build')]
param(
    [string] $SourceRoot,
    [Parameter(Mandatory, ParameterSetName='Build')][string] $OutputRoot,
    [string] $ToolCache,
    [Parameter(Mandatory, ParameterSetName='Prepare')][switch] $PrepareOnly,
    [Parameter(ParameterSetName='Build')][string] $ReceiptPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if (-not $SourceRoot) { $SourceRoot = Join-Path $PSScriptRoot '../..' }
if (-not $ToolCache) { $ToolCache = Join-Path $PSScriptRoot '../../.local/connector-exe-toolchain' }
$SourceRoot = (Resolve-Path -LiteralPath $SourceRoot).Path
$ToolCache = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ToolCache)
if (-not $PrepareOnly) {
    $OutputRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputRoot).TrimEnd('\')
    if (Test-Path -LiteralPath $OutputRoot) { throw 'Choose a new output directory.' }
    if ($ToolCache -eq $OutputRoot -or $ToolCache.StartsWith($OutputRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The tool cache must be outside the executable output directory.'
    }
    if ($ReceiptPath) {
        $ReceiptPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReceiptPath)
        if ($ReceiptPath -eq $OutputRoot -or $ReceiptPath.StartsWith($OutputRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
            throw 'The build receipt must be outside the executable output directory.'
        }
        if (Test-Path -LiteralPath $ReceiptPath) { throw 'Choose a new receipt file.' }
    }
}

# Keep these values independent of any supplied source folder or cache.
$pins = [ordered]@{
    schemaVersion = 1
    compilerSha256 = '2dc1461b1a6e95be9c1beceb4b263141b7bb90e704029344a0c2d1a5693d9007'
    archives = @(
        [ordered]@{id='microsoft.net.compilers.toolset'; version='4.14.0'; sha256='941a9cf3ea618d88d01a3dd6b1a45a06bcf07716a9f81ce4031caa3edd24a845'}
        [ordered]@{id='microsoft.netframework.referenceassemblies.net48'; version='1.0.3'; sha256='8a7e348538e7eb91351696911689f49e3d4f63f8bab517432bbe159b8b1104a2'}
    )
    references = @(
        [ordered]@{name='mscorlib.dll'; sha256='6b35530467b914b0b195146ca1d1485ddd219afaad6461103f16f54e952f75a9'}
        [ordered]@{name='System.dll'; sha256='2fe343569f794f2ca92ee14a41875571a9f21bf92637b8f8ee86306534209cca'}
        [ordered]@{name='System.Windows.Forms.dll'; sha256='0b0bc1f2ebfefe0cf827b2e2a0caa3fb8c772d84df26ab8e40abe98e0f2eb300'}
        [ordered]@{name='System.Drawing.dll'; sha256='65a42d3e5bd4508e3c75133cd1967301a84b5dae6698f300cd831ff79c54b611'}
        [ordered]@{name='System.Web.Extensions.dll'; sha256='7512218c4a6a83de0cdbb8a25240b8b5ee542f93ff9b31acfbf9f7399394450e'}
        [ordered]@{name='System.Security.dll'; sha256='c867ee14fef732c5803c67a5a00797ef62080b29ce71f6fb14e1af325c8d2a3d'}
    )
}

function Assert-FileDigest([string] $Path, [string] $Expected) {
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Expected) {
        throw "SHA-256 mismatch for $([IO.Path]::GetFileName($Path))."
    }
}

function Get-VerifiedArchive {
    param([string] $Id, [string] $Version, [string] $Sha256, [string] $WorkDirectory)
    $fileName = "$Id.$Version.zip"
    $cached = Join-Path $ToolCache $fileName
    $download = Join-Path $WorkDirectory $fileName
    if (Test-Path -LiteralPath $cached -PathType Leaf) {
        Copy-Item -LiteralPath $cached -Destination $download
    } else {
        $url = "https://api.nuget.org/v3-flatcontainer/$Id/$Version/$Id.$Version.nupkg"
        Invoke-WebRequest -Uri $url -UseBasicParsing -OutFile $download -TimeoutSec 300
    }
    Assert-FileDigest $download $Sha256
    if (-not (Test-Path -LiteralPath $cached)) {
        [IO.File]::Copy($download, $cached, $false)
    }
    return $download
}

New-Item -Path $ToolCache -ItemType Directory -Force | Out-Null
$parent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$work = Join-Path $parent ('wonderkid-exe-build-' + [Guid]::NewGuid().ToString('N'))
New-Item -Path $work -ItemType Directory | Out-Null
Push-Location -LiteralPath $SourceRoot
try {
    $compilerArchive, $referenceArchive = $pins.archives
    $roslyn = Get-VerifiedArchive @compilerArchive -WorkDirectory $work
    $framework = Get-VerifiedArchive @referenceArchive -WorkDirectory $work
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($roslyn, (Join-Path $work 'compiler'))
    [IO.Compression.ZipFile]::ExtractToDirectory($framework, (Join-Path $work 'framework'))
    $compiler = Join-Path $work 'compiler/tasks/net472/csc.exe'
    $references = Join-Path $work 'framework/build/.NETFramework/v4.8'
    Assert-FileDigest $compiler $pins.compilerSha256
    foreach ($reference in $pins.references) {
        Assert-FileDigest (Join-Path $references $reference.name) $reference.sha256
    }
    # Leave a review copy for the distribution input lock. Only the freshly
    # extracted compiler and its pinned sibling assemblies run during a build.
    $cachedCompiler = Join-Path $ToolCache 'compiler/tasks/net472/csc.exe'
    if (-not (Test-Path -LiteralPath $cachedCompiler)) {
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($cachedCompiler)) | Out-Null
        [IO.File]::Copy($compiler, $cachedCompiler, $false)
    }
    Assert-FileDigest $cachedCompiler $pins.compilerSha256
    $receipt = ConvertTo-Json -InputObject $pins -Depth 4 -Compress
    if ($PrepareOnly) { Write-Output $receipt; return }

    $common = @(
        '/nologo', '/noconfig', '/nostdlib+', '/deterministic+', '/debug-', '/optimize+', '/platform:x64', "/pathmap:$SourceRoot=/_/src"
        ('/reference:' + (Join-Path $references 'mscorlib.dll'))
        ('/reference:' + (Join-Path $references 'System.dll'))
    )
    $launcher = Join-Path $work 'Wonderkid Connector.exe'
    $launcherArgs = @(
        '/target:winexe'
        '/win32icon:branding/wonderkid-v1/windows/wonderkid.ico'
        '/resource:installer/brand/BarlowCondensed-ExtraBoldItalic.ttf,Wonderkid.DisplayFont'
        '/resource:installer/brand/wordmark-on-dark.png,Wonderkid.Wordmark'
        ('/reference:' + (Join-Path $references 'System.Windows.Forms.dll'))
        ('/reference:' + (Join-Path $references 'System.Drawing.dll'))
        ('/reference:' + (Join-Path $references 'System.Web.Extensions.dll'))
        ('/out:' + $launcher)
        'installer/WonderkidConnector.cs'
    )
    & $compiler @common @launcherArgs
    if ($LASTEXITCODE -ne 0) { throw 'Launcher compilation failed.' }

    $helper = Join-Path $work 'WonderkidSessionHelper.exe'
    $helperArgs = @(
        '/target:exe'
        ('/reference:' + (Join-Path $references 'System.Security.dll'))
        ('/out:' + $helper)
        'installer/WonderkidCredential.cs'
    )
    & $compiler @common @helperArgs
    if ($LASTEXITCODE -ne 0) { throw 'Session helper compilation failed.' }

    New-Item -Path $OutputRoot -ItemType Directory | Out-Null
    New-Item -Path (Join-Path $OutputRoot 'runtime') -ItemType Directory | Out-Null
    foreach ($entry in @(
        @{From=$launcher; Path='Wonderkid Connector.exe'}
        @{From=$helper; Path='runtime/WonderkidSessionHelper.exe'}
    )) {
        $target = Join-Path $OutputRoot $entry.Path
        [IO.File]::Copy($entry.From, $target, $false)
        [pscustomobject]@{
            Path = $entry.Path
            Sha256 = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    }
    if ($ReceiptPath) {
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($ReceiptPath)) | Out-Null
        $bytes = [Text.Encoding]::UTF8.GetBytes($receipt)
        $file = [IO.File]::Open($ReceiptPath, 'CreateNew', 'Write', 'None')
        try { $file.Write($bytes, 0, $bytes.Length) } finally { $file.Dispose() }
    }
} finally {
    Pop-Location
    $resolvedWork = (Resolve-Path -LiteralPath $work).Path
    if ((Split-Path -Parent $resolvedWork).TrimEnd('\') -eq $parent.TrimEnd('\') -and
        (Split-Path -Leaf $resolvedWork) -match '^wonderkid-exe-build-[a-f0-9]{32}$' -and
        -not ((Get-Item -LiteralPath $resolvedWork).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $resolvedWork -Recurse -Force
    }
}

