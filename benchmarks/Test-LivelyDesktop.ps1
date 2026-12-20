[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $StageDirectory,
    [Parameter(Mandatory)] [string] $VideoPath,
    [ValidateRange(15, 180)] [int] $TimeoutSeconds = 45,
    [switch] $UseExistingTestProfile
)

$ErrorActionPreference = 'Stop'
$stage = (Resolve-Path -LiteralPath $StageDirectory).ProviderPath
$video = (Get-Item -LiteralPath $VideoPath).FullName
if (!(Test-Path -LiteralPath $video -PathType Leaf) -or [IO.Path]::GetExtension($video) -ne '.mp4') {
    throw 'Specify a local MP4 video file for the MPV test.'
}

$executables = @{
    Core = Join-Path $stage 'Lively.exe'
    Picker = Join-Path $stage 'Plugins/UI/Lively.UI.WinUI.exe'
    Video = Join-Path $stage 'Plugins/Mpv/mpv.exe'
    Web = Join-Path $stage 'Plugins/WebView2/Lively.Player.WebView2.exe'
}
foreach ($path in $executables.Values) {
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Incomplete stage. Missing $path"
    }
}
if ((Get-Content -LiteralPath (Join-Path $stage 'Nlog.config') -Raw) -notmatch '/Lively Lite/logs/') {
    throw 'Pass the stage built from the Lively Lite source.'
}

$sessionId = (Get-Process -Id $PID).SessionId
if ($sessionId -eq 0 -or !(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object SessionId -eq $sessionId)) {
    throw 'Run the test from an unlocked Explorer desktop.'
}
if (!('LivelySmokeDesktop' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class LivelySmokeDesktop
{
    [DllImport("kernel32.dll")]
    private static extern uint GetCurrentThreadId();

    [DllImport("user32.dll")]
    private static extern IntPtr GetThreadDesktop(uint threadId);

    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern bool GetUserObjectInformationW(IntPtr handle, int index, out int value, int size, out int needed);

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);

    public static int ForegroundProcessId()
    {
        uint processId;
        GetWindowThreadProcessId(GetForegroundWindow(), out processId);
        return (int)processId;
    }

    public static bool HasInput()
    {
        const int UOI_IO = 6;
        IntPtr desktop = GetThreadDesktop(GetCurrentThreadId());
        int value, needed;
        return desktop != IntPtr.Zero &&
               GetUserObjectInformationW(desktop, UOI_IO, out value, sizeof(int), out needed) && value != 0;
    }
}
'@
}
$foreground = Get-Process -Id ([LivelySmokeDesktop]::ForegroundProcessId()) -ErrorAction SilentlyContinue
if (![LivelySmokeDesktop]::HasInput() -or !$foreground -or $foreground.ProcessName -in 'LockApp', 'LogonUI') {
    throw 'The current desktop is not receiving input. Unlock Windows before running the smoke test.'
}
if (Get-Process -Name Lively,Lively.UI.WinUI -ErrorAction SilentlyContinue | Where-Object SessionId -eq $sessionId) {
    throw 'Exit any existing Lively or Lively Lite process before starting the smoke test.'
}

$profileDirectory = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Lively Lite'
$settingsPath = Join-Path $profileDirectory 'Settings.json'
$layoutPath = Join-Path $profileDirectory 'WallpaperLayout.json'
if (Test-Path -LiteralPath $profileDirectory) {
    if (!$UseExistingTestProfile) {
        throw 'This account already has Lite data. Use a disposable account, or -UseExistingTestProfile for a dedicated test profile.'
    }
    $settings = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
    if ($settings.Startup -or $settings.DesktopAutoWallpaper) {
        throw 'Turn off Start with Windows and the static desktop wallpaper underlay in the dedicated test profile.'
    }
    if ($settings.IsFirstRun) {
        throw 'Complete first-run onboarding in the dedicated test profile and close Lively Lite before running the test.'
    }
} else {
    $null = [IO.Directory]::CreateDirectory($profileDirectory)
    # An older compatible version triggers bundle extraction without the first-run picker prompt.
    $settingsFile = [IO.File]::Open($settingsPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
    try {
        $settingsJson = [Text.Encoding]::UTF8.GetBytes('{"Startup":false,"IsFirstRun":false,"AppVersion":"2.2.0.0"}')
        $settingsFile.Write($settingsJson, 0, $settingsJson.Length)
    } finally { $settingsFile.Dispose() }
}

function Wait-SmokeResult {
    param([string] $Description, [scriptblock] $Probe)

    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $result = & $Probe
        if ($result) { return $result }
        Start-Sleep -Milliseconds 400
    } while ($clock.Elapsed.TotalSeconds -lt $TimeoutSeconds)
    throw "Timed out waiting for $Description. Review Lite's logs in $profileDirectory."
}

function Get-StageChild {
    param([string] $Path, [int] $ParentId)

    $name = [IO.Path]::GetFileName($Path)
    Get-CimInstance Win32_Process -Filter "Name='$name' AND ParentProcessId=$ParentId AND SessionId=$sessionId" |
        Where-Object ExecutablePath -eq ([IO.Path]::GetFullPath($Path)) |
        Select-Object -First 1
}

function Assert-CoreAlive {
    param([Diagnostics.Process] $Core)

    if ($Core.HasExited) { throw "The staged core exited unexpectedly with code $($Core.ExitCode)." }
}

function Invoke-CoreCommand {
    param([string] $Arguments)

    Assert-CoreAlive $core
    $command = Start-Process -FilePath $executables.Core -ArgumentList $Arguments -WorkingDirectory $stage -WindowStyle Hidden -PassThru
    if (!$command.WaitForExit(10000) -or $command.ExitCode -ne 0) {
        throw 'The staged command-line client did not exit successfully.'
    }
}

function Get-BundledWebWallpaper {
    if (!(Test-Path -LiteralPath $settingsPath -PathType Leaf)) { return }
    try { $settings = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json }
    catch { return } # The initializer may be saving settings.
    $library = Join-Path $settings.WallpaperDir 'wallpapers'
    if (!(Test-Path -LiteralPath $library -PathType Container)) { return }
    foreach ($directory in Get-ChildItem -LiteralPath $library -Directory) {
        $metadataPath = Join-Path $directory.FullName 'LivelyInfo.json'
        if (!(Test-Path -LiteralPath $metadataPath -PathType Leaf)) { continue }
        try { $metadata = Get-Content -LiteralPath $metadataPath -Raw | ConvertFrom-Json }
        catch { continue }
        if ($metadata.Title -eq 'Fluids' -and $metadata.Type -eq 1 -and
            (Test-Path -LiteralPath (Join-Path $directory.FullName $metadata.FileName) -PathType Leaf)) {
            return $directory.FullName
        }
    }
}

function Get-ActiveWebPlayer {
    Assert-CoreAlive $core
    $player = Get-StageChild $executables.Web $core.Id
    if (!$player) { return }
    $browser = Get-CimInstance Win32_Process -Filter "Name='msedgewebview2.exe' AND ParentProcessId=$($player.ProcessId) AND SessionId=$sessionId"
    if ($browser) { return $player }
}

function Assert-SavedWallpaper {
    param([string] $WallpaperDirectory)

    $null = Wait-SmokeResult 'the selected wallpaper in the saved layout' {
        Assert-CoreAlive $core
        if (Test-Path -LiteralPath $layoutPath -PathType Leaf) {
            try {
                $layout = Get-Content -LiteralPath $layoutPath -Raw | ConvertFrom-Json
                $layout | Where-Object LivelyInfoPath -eq $WallpaperDirectory | Select-Object -First 1
            } catch { } # The core may be writing the layout.
        }
    }
}

function Get-ActiveVideoFile {
    Assert-CoreAlive $core
    $player = Get-StageChild $executables.Video $core.Id
    if (!$player -or !(Test-Path -LiteralPath $layoutPath -PathType Leaf)) { return }
    try { $layout = Get-Content -LiteralPath $layoutPath -Raw | ConvertFrom-Json }
    catch { return }
    foreach ($entry in $layout) {
        $metadataPath = Join-Path $entry.LivelyInfoPath 'LivelyInfo.json'
        if (!(Test-Path -LiteralPath $metadataPath -PathType Leaf)) { continue }
        try { $metadata = Get-Content -LiteralPath $metadataPath -Raw | ConvertFrom-Json }
        catch { continue }
        if ($metadata.Type -ne 7 -or !$metadata.FileName) { continue }
        $mediaPath = if ([IO.Path]::IsPathRooted($metadata.FileName)) { $metadata.FileName }
            else { Join-Path $entry.LivelyInfoPath $metadata.FileName }
        if ((Test-Path -LiteralPath $mediaPath -PathType Leaf) -and
            $player.CommandLine -like ('*' + [WildcardPattern]::Escape($mediaPath) + '*')) {
            return $mediaPath
        }
    }
}

$core = $null
try {
    $core = Start-Process -FilePath $executables.Core -WorkingDirectory $stage -WindowStyle Hidden -PassThru
    $webWallpaper = Wait-SmokeResult 'the bundled Fluids wallpaper' {
        Assert-CoreAlive $core
        Get-BundledWebWallpaper
    }
    Invoke-CoreCommand ('setwp --file "{0}"' -f $webWallpaper)
    $firstWebPlayer = Wait-SmokeResult 'the WebView2 host and browser process' { Get-ActiveWebPlayer }
    Assert-SavedWallpaper $webWallpaper
    Write-Host 'The bundled Fluids wallpaper reached WebView2 and was saved.'

    if (!(Get-StageChild $executables.Picker $core.Id)) {
        Invoke-CoreCommand 'app --showApp true'
    }
    $picker = Wait-SmokeResult 'the picker window' {
        Assert-CoreAlive $core
        $child = Get-StageChild $executables.Picker $core.Id
        if ($child) {
            $window = Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
            if ($window -and $window.MainWindowHandle -ne [IntPtr]::Zero) { $window }
        }
    }
    if (!$picker.CloseMainWindow()) { throw 'Could not request a normal picker window close.' }
    $null = Wait-SmokeResult 'the picker child to exit' {
        Assert-CoreAlive $core
        !(Get-StageChild $executables.Picker $core.Id)
    }
    $webPlayer = Get-ActiveWebPlayer
    if (!$webPlayer -or $webPlayer.ProcessId -ne $firstWebPlayer.ProcessId -or
        $webPlayer.CreationDate -ne $firstWebPlayer.CreationDate) {
        throw 'The existing wallpaper player did not survive picker closure.'
    }
    Write-Host 'The picker exited normally while its core and wallpaper remained running.'

    Invoke-CoreCommand 'app --shutdown true'
    if (!$core.WaitForExit($TimeoutSeconds * 1000)) { throw 'The first staged core did not exit.' }
    $core = Start-Process -FilePath $executables.Core -WorkingDirectory $stage -WindowStyle Hidden -PassThru
    $restoredWebPlayer = Wait-SmokeResult 'the automatically restored WebView2 wallpaper' { Get-ActiveWebPlayer }
    if ($restoredWebPlayer.ProcessId -eq $firstWebPlayer.ProcessId -and
        $restoredWebPlayer.CreationDate -eq $firstWebPlayer.CreationDate) {
        throw 'The WebView2 process was left over from the first core.'
    }
    Assert-SavedWallpaper $webWallpaper
    Write-Host 'A fresh core started WebView2 from the saved layout without a selection command.'

    Invoke-CoreCommand ('setwp --file "{0}"' -f $video)
    $activeVideo = Wait-SmokeResult 'MPV and the selected video layout' { Get-ActiveVideoFile }
    if ((Get-FileHash -LiteralPath $activeVideo -Algorithm SHA256).Hash -ne
        (Get-FileHash -LiteralPath $video -Algorithm SHA256).Hash) {
        throw 'MPV started a video that differs from the supplied fixture.'
    }
    Write-Host 'MPV started with the supplied video.'
}
finally {
    if ($core -and !$core.HasExited) {
        try {
            Invoke-CoreCommand 'app --shutdown true'
            if (!$core.WaitForExit($TimeoutSeconds * 1000)) { Write-Warning 'The staged core stayed open. Use its tray icon to exit.' }
        } catch { Write-Warning "Could not close the staged core. $($_.Exception.Message)" }
    }
}
