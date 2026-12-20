# Desktop smoke test

Run from an unlocked interactive Windows desktop after [staging Lively Lite](../packaging/README.md). Close any existing Lively instance and use a disposable Windows account. Use a short local MP4 with visible motion. Follow the staging instructions for `DOTNET_ROOT_X64` if the stage uses a workspace-local runtime.

```powershell
powershell -NoProfile -File .\benchmarks\Test-LivelyDesktop.ps1 `
    -StageDirectory ..\lively-lite-stage -VideoPath C:\Testing\motion.mp4
```

The script selects the bundled Fluids wallpaper and finds the WebView2 host and browser processes. It requests a normal picker close and checks that the core and the same wallpaper player stay alive. It then shuts the core down and relaunches it without selection arguments, checks for a newly restored WebView2 player and the saved Fluids layout, and verifies that MPV opens the supplied video or a byte-identical library copy.

With a fresh Windows account, the test creates initial Lite settings with startup and onboarding disabled. Use `-UseExistingTestProfile` only for a dedicated Lite test profile that has completed onboarding. The test changes that profile's selected wallpaper, may add a video to its library, and leaves its settings and test files in place. It requests normal app shutdown at the end and does not terminate an existing unrelated instance.

## Visual and interactive checks

1. Open the picker from the tray. Verify the bundled collection is present, browse thumbnails, and import a local MP4 through the picker.
2. Select the video, close the picker, and verify motion on the desktop. Maximize a window and verify playback pauses. Uncover the desktop and verify playback resumes.
3. Switch to Fluids. Move the pointer over the desktop and check that the simulation responds. Verify desktop icons still open. Repeat the cover and uncover check.
4. Open and close the picker while the wallpaper is running. Confirm it leaves the desktop running and opens again from the tray.
5. Exit from the tray, start the staged executable again, and confirm the same wallpaper is visible without reselecting it.
6. On a two-monitor setup, repeat wallpaper selection, pause and restore in per-monitor, span, and duplicate layouts. Disconnect and reconnect a display and check its restored placement.
7. If using screensavers, start one from the app with an active wallpaper, dismiss it by moving the mouse or pressing a key, and verify desktop playback resumes.
