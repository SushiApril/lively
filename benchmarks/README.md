# Lively Lite: benchmark before optimizing

Upstream release: **v2.2.1.0**, commit `6860a4093fc50058c4815908658a4391c4449935`.

See the [measured results](RESULTS.md) for the locked-idle comparison and the original release scenarios.

The fork preserves the original wallpaper library, selection, and playback, including bundled interactive wallpapers. The benchmark compares the full process tree so that the core, wallpaper engines, and picker costs are visible.

## Run the unmodified release first

Stage the unmodified v2.2.1.0 payload in an unlocked interactive Windows session with [the staging script](../packaging/README.md). Run both builds without startup registration, with the same GPU, driver, Desktop Runtime, and benchmark workloads for a source comparison. Treat measurements on a newer runtime as a separate comparison.

Use the same physical machine, Windows build, monitor arrangement, resolution and refresh rate, GPU selection, power mode, plugged-in status, and identical local wallpaper files/settings for both builds. Record the wallpaper title/type, codec/resolution/FPS (video), player, hardware decoding setting, and any other apps open. Disable unrelated workloads during a run; do not change them between runs. Use the same Lively configuration throughout each pair.

Run at least three 60-second samples after 30 seconds of warm-up, in each state:

| Scenario | Setup |
| --- | --- |
| Core idle | All wallpapers closed; selector closed. |
| Video active | Select the fixed test video, close the selector, and show the desktop. |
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

To validate harness helpers without launching Lively:

```powershell
powershell -NoProfile -File .\benchmarks\Measure-Lively.ps1 -SelfTest
```
