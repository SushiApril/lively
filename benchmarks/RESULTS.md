# Lively Lite benchmark results

## Matched idle comparison

On one Windows 11 x64 laptop, the Lite core used **55% less private memory** and **31% less working-set memory** while idle at the Windows sign-in screen. Each build ran alone, with the wallpaper closed and the picker closed. Application logs confirmed the desktop stayed locked for the trials.

| Metric | Official Lively v2.2.1.0 | Lively Lite |
| --- | ---: | ---: |
| Private bytes | 80.19 MiB | 36.28 MiB |
| Working set | 175.23 MiB | 121.56 MiB |
| Dedicated GPU memory | 11.50 MiB | 0 MiB |
| Shared GPU memory | 2.62 MiB | 0 MiB |
| CPU utilization | 0% | 0% |
| Peak GPU engine utilization | 0% | 0% |

Each value is the median of three trial medians. Each trial used a 30-second warm-up and a 60-second sample. All samples contained only the core process. Private bytes measure committed private memory. The working set counts resident pages, including shared pages. The sampler reported 0% CPU and GPU engine utilization in this scenario.

The official payload was extracted from the upstream v2.2.1.0 installer, which contains an x64 app and corresponds to source revision 6860a4093fc50058c4815908658a4391c4449935. The measured Lite build was 29f21c7. Both used x64 .NET Desktop Runtime 9.0.23 on Windows build 26300 with one 2560 × 1440 display at 165 Hz, AC power, and the same power plan. The Lite build defers hardware diagnostics and update checks, uses native message windows, and stops playback polling when there is no wallpaper.

## Staged .NET 10 build

The runnable x64 build used **35.04 MiB of private bytes** and **118.28 MiB of working set** in three more locked-idle trials under the same scenario. This build corresponds to application source at c001d86 and ran on .NET Desktop Runtime 10.0.16 with Windows App SDK 2.7.2. Its results include the runtime changes. The matched .NET 9 runs above provide the same-runtime comparison.

A clean start unpacked all 12 stock wallpapers and opened the picker. The staged application's process checks verified normal picker exit with the wallpaper still running, WebView2 startup, restart restoration, switching to hardware-decoded MPV, lock-screen pause, and player exit when closing the wallpaper. The installer payload assets were retained, including the original wallpaper licenses.

## Original release on the unlocked desktop

| Scenario | Working set | Private bytes |
| --- | ---: | ---: |
| Core idle | 178.17 MiB | 79.49 MiB |
| Video covered by a maximized app | 395.71 MiB | 373.37 MiB |

These are medians of three trials. The covered-video trial used a local 1920 × 1080 H.264 pattern at roughly 30 fps. MPV reported the D3D11VA hardware decoder and a paused playback state. MPV alone accounted for about 278 MiB of private memory in the first covered-video trial.

The fixture was generated with the official payload's MPV executable and retained unchanged across playback checks.

    .\Plugins\Mpv\mpv.com --no-config --no-audio --of=mp4 --ovc=libx264 --ovcopts=preset=ultrafast,crf=23,threads=2 --o=pattern-1080p30.mp4 'av://lavfi:testsrc2=size=1920x1080:rate=30:duration=12'

## Runtime checks and remaining measurements

After correcting duplicate-instance startup, the .NET 9 Lite preview opened the WinUI picker and closed it successfully while the wallpaper processes stayed alive. A fresh core restored the bundled Fluids wallpaper without a selection command. The core switched to hardware-decoded MPV, paused it at the lock screen, and removed the player when asked to close the wallpaper.

The paired performance result covers idle on the locked desktop. The active video and interactive comparisons, picker timings, desktop input checks, and multi-monitor checks remain open. Power draw was outside the sampler's metrics. The [benchmark procedure](README.md) and [desktop smoke test](Desktop-smoke-test.md) describe how to reproduce the runs and complete the interaction checks.
