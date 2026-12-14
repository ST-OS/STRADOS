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
| STRADOS | source `fb254f48`, fat LTO, `codegen-units=1`, `target-cpu=x86-64-v3`, 23,433,728 bytes, SHA-256 `F40D56A80E7EBBDCEF80A62EE272F15CF5B7910429F84D08CC02F76D3C74214D` |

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
the frame was waiting on the CPU rather than the GPU. The in-game A/B below is
the GPU-bound case (84–87% card busy): the wait is not on the critical path,
and FPS and present spacing show no consistent change.

The test is `#[ignore]`d so it does not run in CI; it takes about 17 seconds
and its numbers belong to the machine that ran it.

## Binary size and startup

| | Baseline | STRADOS | Change |
|---|---:|---:|---:|
| `larp.exe` size | 29,920,256 B | 23,433,728 B | -6,486,528 B (-21.7%) |
| `larp.exe --version`, 20 runs (median, min–max) | 18.6 ms (17.7–34.3) | 18.7 ms (18.0–21.3) | no clear difference |

The smaller binary is fat LTO removing code no reachable path uses. Both
start in roughly 18–19 ms on a median run (one baseline run took 34 ms);
startup is not claimed as a win.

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

## Load path, identity and packaging

Every measured session starts `bin\larp.exe` directly with the environment
`bin\launch.ps1` sets (the same environment `series-s.cmd` uses), in the
deployed `E:\STRADOS` install, with the snapshot's saves and options. The
latest STRADOS runs, which include the gameplay sessions below, log:

- the header `STRADOS        build v0.1.0 (STRADOS performance fork of
  LarpCity), commit fb254f48981d`, executable 23,433,728 bytes, SHA-256
  `f40d56a8…`;
- `shader replacements: ... usable=88 ... refused=0` from the matching
  `bin\shader-replace` folder (160 files, 6,429,336 bytes);
- `ViceHook.dll` loaded and `Kerosene.asi` handed to it;
- the 60 FPS cap held on the menu (`60.0 fps, 16.7 ms/frame`), presents at a
  median 16.7 ms and p99 16.8–17.0 ms while the card was 4–5% busy;
- the window closed with `WM_CLOSE` and the process exited cleanly.

This validates the install, the identity, the mod loader and the pacing path.
It is not the FPS comparison.

## In-game A/B: static spawn view

An input-free **menu** A/B (two interleaved pairs, same install, 60 FPS cap)
put both builds at a 59.8–60.0 FPS median with a p99 present spacing of
16.9–17.0 ms. The menu is vblank-quantized and only 4–5% GPU-busy, so it
cannot separate the builds. Both binaries used the same (v1.3.0) replacement
folder in that early test.

The gameplay comparison uses a route that needs nobody at the keyboard:

- `tools\bench-session.ps1` restores the same snapshot (saves, `settings.ini`,
  `menu_style.ini`, `options.ini`), installs one `larp.exe` over
  `bin\larp.exe`, starts it directly with the environment `bin\launch.ps1`
  sets, keeps the title's window in the foreground (it ignores pad input while
  inactive), plays `tools\bench-route.txt`, closes it with `WM_CLOSE` at 190 s
  and archives the play log.
- The route makes four 300 ms A presses that load the snapshot's garage save,
  then sends no input. The player stands still, so every measured window is
  the same spawn view.
- `tools\bench-matrix.ps1` runs one discarded warm-up per build, then three
  measured pairs with the order alternating (baseline→STRADOS,
  STRADOS→baseline, baseline→STRADOS), 15 s between sessions. Only the
  executable changes between runs.
- A log that never leaves the menu (draws about 11) is rejected by the
  gameplay-window check and the session is repeated once under the same label.
  All six runs below passed that check.
- `tools\benchmark_pairs.py` measures from 30 s after the first window with at
  least 5,000 draws (load and pipeline warm-up excluded) to the end of the
  session, then compares `baseline-<n>` with `strados-<n>`.

Settings: 1920×1080, DLSS Performance (960×544 internal), 60 FPS cap, Series
S. Frame generation is off: DLSS FG is unavailable on this machine and FSR FG
was not enabled. The scene draws 8,000–9,500 draws a frame and the card is
84–87% busy in the steady windows.

| Run | n | Median FPS | p10 FPS | Median ms | Prepare ms | p95 ms | p99 ms | Draws | Busy |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| baseline-1 | 19 | 24.70 | 21.40 | 40.40 | 5.10 | 45.50 | 53.90 | 8,384 | 86% |
| strados-1 | 19 | 23.60 | 16.40 | 42.30 | 5.30 | 47.25 | 61.80 | 8,512 | 87% |
| strados-2 | 19 | 22.50 | 21.90 | 44.50 | 5.40 | 49.45 | 57.00 | 8,946 | 84% |
| baseline-2 | 18 | 21.00 | 19.70 | 47.70 | 5.50 | 57.95 | 67.45 | 7,686 | 76% |
| baseline-3 | 19 | 23.80 | 21.70 | 42.00 | 5.10 | 46.05 | 60.80 | 8,641 | 85% |
| strados-3 | 20 | 22.25 | 21.80 | 44.90 | 5.65 | 49.80 | 59.30 | 9,150 | 84% |

Pair deltas, candidate minus baseline (negative frame time or prepare = the
candidate is faster). "Raw" is the median of every steady window; "matched"
uses only the draws the pair has in common (8,011–9,118, 8,446–9,383 and
8,948–9,334), with the window counts shown.

| Pair | Raw FPS | Raw ms | Raw prepare | Raw p99 | Draws | Matched FPS | Matched ms | Matched prepare | Windows |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | −1.10 | +1.90 | +0.20 | +7.90 | +128 | −1.35 | +2.20 | +0.60 | 16 / 18 |
| 2 | +1.50 | −3.20 | −0.10 | −10.45 | +1,260 | +1.95 | −4.20 | −0.45 | 8 / 18 |
| 3 | −1.55 | +2.90 | +0.55 | −1.50 | +508 | +0.50 | −1.00 | −0.60 | 5 / 15 |

The raw deltas change sign (−1.10, +1.50, −1.55 FPS) and so do the
matched-draw deltas (−1.35, +1.95, +0.50 FPS); prepare time changes sign too
(+0.20, −0.10, +0.55 ms raw; +0.60, −0.45, −0.60 ms matched). The spread is
about ±2 FPS, which is also the run-to-run spread of this scene.

`baseline-2` is the caveat. About 70 s after entering the world its view
changed: draws fell from about 9,200 to 3,365 and the card dropped to 67–77%
busy, so its steady median (7,686 draws, 21.0 FPS) is a different picture.
Only its first eight steady windows overlap the matched band and the other
runs; the pair is shown for transparency, not as evidence of a win. The
candidate also drew more frames than the baseline in every pair (+128, +1,260
and +508), which is why the matched-draw comparison is the fairer of the two.

**What this says:** on this machine, in this scene, STRADOS is not measurably
faster. The scene is GPU/draw-bound: 84–87% card busy, 40–48 ms frames and
only 5.1–5.7 ms of CPU prepare. The frame wait only acts when a frame is
finished before its pacing deadline; at 21–25 FPS this scene never gets
there, and the menu is vblank-quantized. The tighter wait therefore does not
become FPS here. That is the same limitation the frame-wait section above
describes: it measures the wait primitive, not a GPU-bound frame.

What is measured and defensible:

- the frame wait returns a median 1 µs after its deadline instead of 318 µs;
- the release binary is 21.7% smaller (fat LTO);
- no consistent in-game regression or gain outside the ±2 FPS scene noise;
- the install, identity, shader folder and mod loader work in the runs above.

A faster claim needs a scene where the CPU or draw submission is the limit, or
a change that reduces the draw work itself. The VODKA modules aimed at that
(`submitahead`, `cullfirst`, ...) are a separate port with their own
benchmarks; they are not in this release.

To repeat the comparison on this machine:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\bench-matrix.ps1 `
  -BaselineExe D:\Games\STRADOS-baseline\baseline-larp.exe `
  -CandidateExe D:\Games\STRADOS\dist\STRADOS\bin\larp.exe

python tools\benchmark_pairs.py E:\STRADOS\logs\bench-*.log
```

The logs are written under `E:\STRADOS\logs` and are not committed: they are
game-derived and large. `bench-matrix.ps1` defaults to three pairs, and
`benchmark_pairs.py` exits non-zero if a log has fewer than 10 steady windows.
