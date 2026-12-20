[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $OutputDirectory,

    [string] $InstallerPath,

    [string] $InnoExtractPath = 'innoextract.exe',

    [string] $DotnetPath = 'dotnet.exe',

    [switch] $Baseline
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Publish-LivelyProject {
    param(
        [string] $Project,
        [string] $Destination,
        [string[]] $ProjectProperties = @()
    )

    & $dotnet publish $Project --configuration Release --runtime win-x64 --no-self-contained `
        --output $Destination -p:UseSharedCompilation=false @ProjectProperties
    if ($LASTEXITCODE -ne 0) {
        throw "Publishing $Project failed with exit code $LASTEXITCODE."
    }
}

function Assert-StageFiles {
    param([string] $Path, [int] $RuntimeMajor)

    $requiredFiles = @(
        'Lively.exe'
        'Lively.runtimeconfig.json'
        'Plugins\UI\Lively.UI.WinUI.exe'
        'Plugins\UI\Lively.UI.WinUI.runtimeconfig.json'
        'Plugins\WebView2\Lively.Player.WebView2.exe'
        'Plugins\WebView2\Lively.Player.WebView2.exe.config'
        'Plugins\Mpv\mpv.exe'
        'Plugins\Watchdog\Lively.Watchdog.exe'
        'Plugins\Watchdog\Lively.Watchdog.exe.config'
        'Bundle\themes\0.zip'
        (0..5 | ForEach-Object { "Bundle\wallpapers\$_.zip" })
    )
    foreach ($file in $requiredFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $Path $file) -PathType Leaf)) {
            throw "Staged package is missing $file."
        }
    }
    foreach ($relativePath in 'Lively.runtimeconfig.json', 'Plugins\UI\Lively.UI.WinUI.runtimeconfig.json') {
        $runtime = (Get-Content -LiteralPath (Join-Path $Path $relativePath) -Raw | ConvertFrom-Json).runtimeOptions
        $desktop = @($runtime.frameworks | Where-Object name -eq 'Microsoft.WindowsDesktop.App')
        if ($runtime.tfm -ne "net$RuntimeMajor.0" -or $desktop.Count -ne 1 -or $desktop[0].version -notlike "$RuntimeMajor.*") {
            throw "Staged $relativePath does not target .NET Desktop Runtime $RuntimeMajor."
        }
    }
}

$extractor = (Get-Command -Name $InnoExtractPath -CommandType Application).Source
if (-not $Baseline) {
    $dotnet = (Get-Command -Name $DotnetPath -CommandType Application).Source
}

$outputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
if (Test-Path -LiteralPath $outputPath) {
    throw "Output already exists. Choose a new directory to protect the existing files: $outputPath"
}
$outputPath = $outputPath.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)

$outputParent = [IO.Path]::GetDirectoryName($outputPath)
$null = [IO.Directory]::CreateDirectory($outputParent)
$outputParent = (Resolve-Path -LiteralPath $outputParent).ProviderPath
$outputPath = Join-Path $outputParent ([IO.Path]::GetFileName($outputPath))
$scratch = Join-Path $outputParent ('lively-stage-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $scratch

$repo = Split-Path -Parent $PSScriptRoot
$sourceRoot = Join-Path $repo 'src\Lively'
$officialInstaller = 'https://github.com/lively-community/lively/releases/download/v2.2.1.0/lively_setup_x86_full_v2210.exe'
$officialHash = '98F4E96BB8E2C416384EEAF48016EADAEA9DCE8263B8D212052775EBCF2D7E34'

try {
    if ($InstallerPath) {
        $installer = (Resolve-Path -LiteralPath $InstallerPath).ProviderPath
    } else {
        $installer = Join-Path $scratch 'lively_setup_x86_full_v2210.exe'
        Write-Host 'Downloading the official Lively v2.2.1.0 release.'
        Invoke-WebRequest -Uri $officialInstaller -UseBasicParsing -OutFile $installer
    }

    $actualHash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash
    if ($actualHash -ne $officialHash) {
        throw "The installer SHA-256 was $actualHash. Expected $officialHash for Lively v2.2.1.0."
    }

    $upstream = Join-Path $scratch 'upstream'
    & $extractor --extract --silent --include app --output-dir $upstream $installer
    if ($LASTEXITCODE -ne 0) {
        throw "innoextract failed with exit code $LASTEXITCODE."
    }
    $upstreamApp = Join-Path $upstream 'app'
    Assert-StageFiles -Path $upstreamApp -RuntimeMajor 9

    $application = $upstreamApp
    if (-not $Baseline) {
        $publishedCore = Join-Path $scratch 'core'
        Publish-LivelyProject -Project (Join-Path $sourceRoot 'Lively\Lively.csproj') -Destination $publishedCore

        $application = Join-Path $scratch 'app'
        $plugins = Join-Path $application 'Plugins'
        $null = [IO.Directory]::CreateDirectory($plugins)
        Get-ChildItem -LiteralPath $publishedCore -Force |
            Where-Object Name -NotIn @('Bundle', 'Plugins') |
            Copy-Item -Destination $application -Recurse
        Copy-Item -LiteralPath (Join-Path $upstreamApp 'Bundle') -Destination $application -Recurse
        Copy-Item -LiteralPath (Join-Path $repo 'LICENSE') -Destination $application

        Get-ChildItem -LiteralPath (Join-Path $upstreamApp 'Plugins') -Force |
            Where-Object Name -NE 'UI' |
            Copy-Item -Destination $plugins -Recurse
        Publish-LivelyProject -Project (Join-Path $sourceRoot 'Lively.UI.WinUI\Lively.UI.WinUI.csproj') `
            -Destination (Join-Path $plugins 'UI') -ProjectProperties @('-p:Platform=x64', '-p:IsMsixRelease=false')

        Assert-StageFiles -Path $application -RuntimeMajor 10
    }

    $application = (Resolve-Path -LiteralPath $application).ProviderPath
    $scratchPrefix = $scratch + [IO.Path]::DirectorySeparatorChar
    if (-not $application.StartsWith($scratchPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Application folder is outside the staging directory.'
    }
    [IO.Directory]::Move($application, $outputPath)
    Write-Host "Lively is staged at $outputPath"
} finally {
    $createdDirectory = Get-Item -LiteralPath $scratch
    if ($createdDirectory.Parent.FullName -eq $outputParent -and
        $createdDirectory.FullName -eq $scratch -and
        -not ($createdDirectory.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $createdDirectory.FullName -Force -Recurse
    }
}
