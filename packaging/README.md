# Local Windows builds

The staging script produces a runnable x64 folder for local testing. It checks the SHA-256 digest from the official Lively v2.2.1.0 release and extracts its application payload. A fork build publishes the core and WinUI picker from this checkout, then adds the original wallpaper collection, themes, MPV, WebView2 player and watchdog from the verified payload. Wallpaper archives retain their individual licenses and attribution. [Upstream release](https://github.com/lively-community/lively/releases/tag/v2.2.1.0) · [Upstream build guide](https://github.com/lively-community/lively/wiki/Building)

## Requirements

- x64 Windows with an interactive desktop session to run the app.
- innoextract 1.9 on PATH or the path to its executable for `-InnoExtractPath`. [innoextract downloads](https://constexpr.org/innoextract/)
- The x64 .NET SDK 10.0.405 or a newer patch in its SDK feature band to build the fork. To run a staged fork build, install the x64 .NET Desktop Runtime 10.0 or use the runtime included with that SDK. Keep the Desktop Runtime on its current servicing patch. The picker includes Windows App SDK 2.7.2 in the staged folder. [SDK and Desktop Runtime downloads](https://dotnet.microsoft.com/en-us/download/dotnet/10.0) · [Support policy](https://dotnet.microsoft.com/en-us/platform/support/policy/dotnet-core) · [Windows App SDK downloads](https://learn.microsoft.com/en-us/windows/apps/windows-app-sdk/downloads)
- Microsoft Visual C++ v14 x64 Redistributable and WebView2 Evergreen Runtime for playback. The packaged WebView2 player and watchdog use .NET Framework 4.7.2 or newer, which Windows 11 includes. [Visual C++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist) · [WebView2 Runtime](https://developer.microsoft.com/en-us/microsoft-edge/webview2/)

## Stage the fork

Run from the repository root in PowerShell.

```powershell
.\packaging\New-LivelyStage.ps1 -OutputDirectory ..\lively-lite-stage
```

Pass `-InstallerPath` to reuse an existing official installer and `-DotnetPath` for a workspace-local SDK. If you omit `-InstallerPath`, the script downloads the pinned release from GitHub. On success it places the verified app in the requested new directory. The script works without running the installer, registering an app, or changing startup settings. Reassemble the folder locally to keep the original wallpaper and player downloads tied to upstream.

For a Microsoft .NET SDK installed into a local folder, set `DOTNET_ROOT_X64` to that folder before starting the app. Launch `Lively.exe` from the staged folder and select a wallpaper from the picker. The tray icon opens the library after closing the picker. Lively Lite keeps its settings and wallpaper library under `%LOCALAPPDATA%\Lively Lite`. To reuse a wallpaper from Lively, import it into the Lite picker.

Run one wallpaper app at a time. Exit the current Lively or Lively Lite instance from its tray menu before launching another build, since both apply wallpapers to the same desktop.

## Stage the official benchmark baseline

```powershell
.\packaging\New-LivelyStage.ps1 -Baseline -OutputDirectory ..\lively-baseline-stage
```

The official installer name contains `x86`. This stage uses the original x64 app payload, including the original core and picker. It uses the upstream Lively profile.

Use x64 .NET Desktop Runtime 9.0.23 to reproduce the official baseline. This runtime reached end of support and was used for the same-runtime comparison of the official and benchmarked fork builds. The release branch targets .NET 10. A comparison that includes the release build also includes the effects of the .NET and Windows App SDK upgrades. [Archived .NET 9 downloads](https://dotnet.microsoft.com/en-us/download/dotnet/9.0) · [Support policy](https://dotnet.microsoft.com/en-us/platform/support/policy/dotnet-core)

For reproducible trials, prepare matching wallpaper files and settings in the two profiles and hold the desktop configuration fixed. See the [benchmark scenarios](../benchmarks/README.md) for measurement steps.
