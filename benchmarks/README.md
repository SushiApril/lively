# Lively Lite: benchmark before optimizing

Upstream release: **v2.2.1.0**, commit `6860a4093fc50058c4815908658a4391c4449935`.

The intended fork preserves the original wallpaper library, selection, and actual playback. It is not a video-only rewrite: bundled web/interactive wallpapers must remain selectable and work. Features outside wallpaper playback and selection (e.g., screensaver, taskbar theming, desktop utilities) are candidates for removal or lazy initialization. Preserve automatic pause and recover/resume behavior.

## Run the unmodified release first

Install the official v2.2.1.0 release from the upstream release page in an interactive Windows session. Do not run benchmark sampling from an isolated shell that cannot see Windows Explorer or the interactive wallpaper processes.

Use the same physical machine, Windows build, monitor arrangement, resolution and refresh rate, GPU selection, power mode, plugged-in status, and identical local wallpaper files/settings for both builds. Record the wallpaper title/type, codec/resolution/FPS (video), player, hardware decoding setting, and any other apps open. Disable unrelated workloads during a run; do not change them between runs. Use the same Lively configuration throughout each pair.

Run at least three 60-second samples after 30 seconds of warm-up, in each state:

| Scenario | Setup |
| --- | --- |
| Core idle | All wallpapers closed; selector closed. |
| Video active | Select one bundled video or fixed locally available MP4, close the selector; show desktop. |
| Video covered | Same wallpaper and settings; maximize another app; wait for automatic pause. |
| Interactive active | Select one bundled web/interactive wallpaper, close selector; show desktop, don't interact. |
| Interactive covered | Same interactive wallpaper; maximize another app; wait for pause. |
| Selector open | Same selected wallpaper, open the wallpaper library, wait for thumbnails to settle. |
| Selector closed again | Close selector; confirm UI process exits and wallpaper remains. |

Example from a regular PowerShell terminal (you have 30 seconds to arrange the foreground window):

```powershell
powershell -NoProfile -File .\benchmarks\Measure-Lively.ps1 -Label baseline-video-active
```

Use different descriptive labels for other scenarios and builds. Use `-SkipGpu` only if GPU counters aren't available. The script records raw per-process CSV, aggregate CSV and JSON summary. Results remain local and are gitignored to avoid accidentally publishing user-specific details.

## Metrics

- Sum of working sets and private bytes (MiB) across Lively's core and descendant processes, including players and UI. Working sets can double-count shared pages; private bytes measure private committed memory, not Task Manager's private working set.
- CPU percent normalized to all logical processors, calculated from process cumulative CPU time and actual elapsed time. Samples affected by process churn are not treated as zero.
- Optional Windows GPU performance counters: most utilized GPU engine attributable to the process tree, plus dedicated/shared memory. GPU engine utilization is not summed across independent engines; unavailable counters are null, not zero.
- Median, p95, max, and mean. Compare medians of at least three runs and inspect individual process CSV. No comparison is valid if core restarts or a workload differs.

## Acceptance criteria

1. Wallpaper library content and imports remain available, and switching wallpaper succeeds.
2. Video, web/interactive playback, desktop icon interaction, monitor handling, pause/resume, and restoration after restart continue to work.
3. The background process tree's RAM and CPU decrease measurably under matching conditions. Initial target: under 50 MiB private bytes for core idle if practical; video and web playback overhead is separately measured, not promised.
4. No optimization is adopted merely from a lower snapshot: repeat runs, check regressions, and document tradeoffs.

## Current status

The upstream core has been built from source with .NET SDK 9.0.321 in Release/win-x64. It compiled with 0 errors, but the upstream package versions produce many NuGet vulnerability and compiler warnings; the full installer and UI have not yet been built.

No trustworthy interactive baseline measurement has been collected so far. The restricted execution environment exposes only its own process set (not Explorer, the user's browser, or the eventual wallpaper playback) and declined to launch the upstream x86 release installer with an illegal DLL relocation error. This is a benchmark blocker, not a zero-usage result.

## Audit hypotheses (not measured improvements)

- Upstream already runs the main WinUI selector as a separate process and shuts it down on ordinary close. Verify its actual process exit instead of assuming that the selector always remains resident.
- Inspect core WPF windows, DI initialization, automatic updater, screensaver dependencies, raw input polling and watchdog. Keep shutdown safety and interactive wallpaper mouse input intact.
- Compare foreground-only pause detection against window-grid polling while preserving the selected playback semantics. Measure actual CPU and responsiveness before changing default behavior.
- Profile MPV/WebView2 descendants separately: direct video decoding and browser-backed animations have different minimum memory requirements.
- Preserve the GPLv3 license and upstream attribution.

To validate harness helpers without launching Lively:

```powershell
powershell -NoProfile -File .\benchmarks\Measure-Lively.ps1 -SelfTest
```
