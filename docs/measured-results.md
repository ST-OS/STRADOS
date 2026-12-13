# STRADOS measured results

These are measurements from the development machine. They say what was
measured, how, and what is still missing. They are not a promise about another
PC: a GPU-bound scene stays GPU-bound.

## Machine and builds

| | |
|---|---|
| CPU | AMD Ryzen 7 5700G, 8 cores / 16 threads |
| GPU | NVIDIA GeForce RTX 3060 Ti 8 GB, driver 617.14 (`32.0.16.1714`) |
| RAM | 64 GB |
| OS | Windows 11 Pro, build 26200 |
| Timer | 1 ms (`timeBeginPeriod(1)`, raised by the runtime) |
| Baseline | LarpCity `4e569df6`, thin LTO, `target-cpu=x86-64-v3`, 29,920,256 bytes, SHA-256 `93F09386B7CD3559E5F3F87FFE96AFF6BDA6E1C35FF612AA140383A05DEEDD44` |
| STRADOS | source `27a7dd61`, fat LTO, `codegen-units=1`, `target-cpu=x86-64-v3`, 23,433,728 bytes, SHA-256 `E21F3D63B10AC0FADBC02A8D0FBE1E93668D131F067A5108D11DC0AC25286E76` |

The two binaries differ by the STRADOS source changes and the release profile.
Both were built on this machine with the same Rust toolchain and the same
`target-cpu`; the baseline is not the installed v1.3.0 release.

## Frame-wait lateness (the spin tail)

This is the change with a direct, repeatable measurement. The test waits for
500 frames at 60 Hz (`16.667 ms`) with a plain sleep and 500 times with the
hybrid sleep + 1.5 ms spin, and records how late each wait returns:
`elapsed - requested wait`, in microseconds. The runtime's 1 ms timer is raised
for the test, as it is in a real session.

```powershell
cargo test -p larp-gpu --lib frame_wait_overshoot_benchmark -- --ignored --nocapture
```

Three consecutive runs on the machine above:

| Run | Wait | Median | p95 | p99 | Max |
|---|---|---:|---:|---:|---:|
| 1 | plain `Sleep` | 317 µs | 502 µs | 558 µs | 789 µs |
| 1 | STRADOS spin tail | 1 µs | 2 µs | 3 µs | 134 µs |
| 2 | plain `Sleep` | 319 µs | 497 µs | 540 µs | 716 µs |
| 2 | STRADOS spin tail | 1 µs | 2 µs | 2 µs | 4 µs |
| 3 | plain `Sleep` | 318 µs | 527 µs | 576 µs | 670 µs |
| 3 | STRADOS spin tail | 1 µs | 2 µs | 2 µs | 119 µs |

At 60 Hz the plain wait gives back about **0.32 ms late on a median frame**
and **0.55 ms late at p99**. The spin tail returns within a few microseconds;
the occasional 100–134 µs maximum is the thread being scheduled away, still
well below the plain sleep's worst case. On a 16.667 ms interval that is about
1.9% of the frame returned to the median frame and 3.3% at p99.

What this should look like in a play log: lower p95/p99 "times between
presents" at a 30/40/60 cap, and fewer late frames. Median FPS only moves when
the frame was waiting on the CPU rather than the GPU.

The test is `#[ignore]`d so it does not run in CI; it takes about 17 seconds
and its numbers belong to the machine that ran it.

## Binary size and startup

| | Baseline | STRADOS | Change |
|---|---:|---:|---:|
| `larp.exe` size | 29,920,256 B | 23,433,728 B | -6,486,528 B (-21.7%) |
| `larp.exe --version`, 20 runs | 18.7–20.3 ms | 18.5–19.9 ms | no clear difference |

The smaller binary is fat LTO removing code no reachable path uses. Both
start in roughly 19–20 ms; startup is not claimed as a win.

## Offline shader translation

`larp.exe translate E:\Xbox\shaders.rpf --jobs 8` on the same shader input,
three interleaved runs each (the first baseline run was a warm-up and is
included; no shader cache is involved):

| Run | Baseline (s) | STRADOS (s) |
|---|---:|---:|
| 1 | 245.97 | 241.63 |
| 2 | 247.11 | 245.07 |
| 3 | 244.38 | 248.65 |
| Median | 245.97 | 245.07 |
| Mean | 245.82 | 245.12 |

The medians differ by 0.9 s (-0.4%), inside the 2.7–7.0 s spread between runs.
**The build flags do not measurably change the offline translator.** That is
expected: the translator is its own CPU-bound batch, while the release changes
target the frame path, cross-crate calls in the running title and memory
pressure during a long session. This result is kept here so the claim is not
overstated.

## Load-path smoke test

The deployed `E:\STRADOS` install was started with its own `series-s.cmd`
launcher path (`bin\launch.ps1 -SeriesS`), left on the main menu for 75 seconds,
and closed with `WM_CLOSE`:

- the log header is `STRADOS        build v0.1.0 (STRADOS performance fork of
  LarpCity), commit 27a7dd61f4e5`;
- the matching `bin\shader-replace` folder was read (88 usable, 0 refused) and
  the two programs the previous package lacked were replaced;
- `ViceHook.dll` loaded and `Kerosene.asi` was handed to it;
- the 60 FPS cap held (`60.0 fps, 16.7 ms/frame`), with presents at a median
  16.7 ms and p99 16.8–17.0 ms while the card was 4–5% busy;
- the title ended cleanly (`window closed (WM_CLOSE)`, launcher `exit 0`).

This validates the install, the identity, the mod loader and the pacing path.
It is a menu, not a gameplay route, so it is not the FPS comparison.

## Still to measure: in-game A/B

An input-free **menu** A/B (two interleaved pairs, same install, 60 FPS cap)
put both builds at a 59.8–60.0 FPS median with a p99 present spacing of
16.9–17.0 ms. The menu is vblank-quantized and only 4–5% GPU-busy, so it
cannot separate the builds and is not counted as a gameplay result. Those runs
still used the v1.3.0 replacement folder for both binaries; the final smoke
test below used the matching one.

The frame-wait test proves the mechanism, not the final frame rate. The
in-game comparison still needs the same route played on both builds:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\ab-run.ps1 `
  -Exe D:\Games\STRADOS-baseline\baseline-larp.exe -Label baseline-1
powershell -NoProfile -ExecutionPolicy Bypass -File tools\ab-run.ps1 `
  -Exe D:\Games\STRADOS\dist\STRADOS\bin\larp.exe -Label strados-1

powershell -NoProfile -ExecutionPolicy Bypass -File tools\benchmark-report.ps1 `
  -Baseline E:\STRADOS\logs\play-baseline-1.log `
  -Log E:\STRADOS\logs\play-strados-1.log
```

Run three interleaved pairs, ideally once on a dense CPU scene and once on a
GPU-bound vista or drive. The report separates median/mean FPS (the headline),
10th-percentile and minimum FPS (what a busy street feels like) and the
p95/p99 present spacing (where the spin tail should show up even when average
FPS is flat). `MedianDraws` and `MedianBusy` are the sanity check that both
runs rendered the same scene.

Until those runs exist, the honest claim is: the frame wait is measurably
tighter, the binary is 21.7% smaller, and the in-game FPS effect is unproven on
this hardware.
