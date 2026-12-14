# STRADOS changelog

STRADOS is a performance fork of [LarpCity](https://github.com/larpcity/larp),
which is itself a fork of the original `larp` compatibility layer. It keeps
LarpCity's install layout, `larp.exe` name, `LARP_*` variables and mod support
on purpose; the changes below are about frame time, not about renaming files.

The source baseline of the first release is LarpCity commit `4e569df6`
(post-v1.3.1 `main`). Every change that comes from another project names it.

## v0.1.0 — first release

### Frame pacing

- Port the **1.5 ms spin tail** from VODKA v0.7.0
  (`crates/larp-gpu/src/frame.rs`). Windows `Sleep` overshoots its deadline by
  roughly 0.5–1.5 ms, so a title pacing at 30/40/60 FPS arrives late on every
  frame; STRADOS sleeps to `deadline - 1.5 ms` and spins the rest. LarpCity's
  cap and `LARP_EVEN_PACING` logic are unchanged, and a spin tail is used for
  both the paced wait and its time-out. A poll shorter than a tick still
  sleeps nothing.
- `LARP_SPIN_WAIT=0` (`off`, `false`) restores a plain sleep, which VODKA does
  not offer. The spin uses part of one core for the last 1.5 ms of a wait; on
  battery or a quiet profile that trade may not be wanted, and nothing else in
  the frame path changes. It also isolates the spin's effect in an A/B run.
- Tests cover the split points (`0`, `< 1.5 ms`, exactly 1.5 ms, `> 1.5 ms`,
  one 60 Hz interval) and that a zero wait returns at once.
- Measured on the development machine (500 waits per variant, three runs): a
  plain 60 Hz `Sleep` returns a median **318 µs** late (p99 558 µs), the spin
  tail a median **1 µs** (p99 2 µs). See
  [docs/measured-results.md](docs/measured-results.md).

### Measured in game

- Three interleaved baseline/STRADOS pairs on a static spawn view, each run
  restoring the same save and following the same scripted route, found **no
  consistent FPS or prepare-time gain**. The scene draws 8,000–9,500 draws a
  frame at about 84–87% card busy, so it is limited by draw/GPU work, not by
  the frame wait; the microbenchmark above measures the wait primitive, not
  FPS.
  Details: [docs/measured-results.md](docs/measured-results.md).
- The matrix is automated and repeatable: `bench-session.ps1` runs one
  session, `bench-matrix.ps1` runs warm-ups and interleaved pairs, and
  `benchmark_pairs.py` prints the steady-window and pair summary. A run that
  never enters the world is rejected rather than counted.

### Build

- **Fat LTO** in the release profile instead of thin LTO (VODKA v0.7.0 builds
  this way). Every title call crosses `larp-hle` → `larp-gpu`; fat LTO merges
  the IR and optimizes the whole program, where thin LTO has to work from
  per-module summaries.
- **`codegen-units = 1`**: no pre-LTO partition boundaries are left for the
  optimizer to respect. The build is slower; the binary is the one that runs.
- `tools/build-strados.ps1` builds with **`target-cpu=x86-64-v3`** (AVX2,
  FMA, BMI2 — Haswell 2013 and Zen 1 and newer), sets `LARP_BUILD`, and
  copies the result and the matching `target\shader-replace` folder to
  `dist/STRADOS/bin`. The shader folder matters: a package that keeps the
  previous release's folder is missing the replacements that changed, and
  those programs fall back to translation. The flag stays in the script, not
  in `.cargo/config.toml`, so an ordinary `cargo build` still runs on older
  CPUs.
- `tools/ab-run.ps1` runs one session of a chosen `larp.exe` in the same
  install and archives `play.log` under a label, so a baseline and a candidate
  see the same settings, cache and launch path.
- `tools/bench-session.ps1` automates one session: it restores the benchmark
  save and settings snapshot, installs the chosen `larp.exe`, starts it
  directly with the launcher's environment and a scripted pad route, keeps
  the game window in the foreground, closes it after a fixed time, and
  archives the log. A log that never reaches the world is rejected.
  `tools/bench-matrix.ps1` runs a discarded warm-up per build and interleaved
  baseline/candidate pairs, so run order is not confounded with the build.
- `tools/benchmark-report.ps1` turns archived logs into median FPS,
  10th-percentile FPS, prepare time and p95/p99 frame time, with a draw-count
  floor to drop menu windows. `tools/benchmark_pairs.py` sums the steady
  windows (after a 30 s world warm-up) and prints per-pair deltas and the
  pooled medians.
- The release binary is **23,433,728 bytes**, 21.7% smaller than the same
  source built with thin LTO (29,920,256 bytes). Offline shader translation
  is unchanged within run-to-run noise; the build changes target the running
  title, not that batch.

### Memory

- **mimalloc commit tuning** from VODKA v0.7.0 (credited there to DarlingLucia
  `03ad2d8` / the MiniXS v2.1 low-spec preset): purge freed pages after
  200 ms instead of 1000 ms, and commit page memory on demand. Less standing
  commit means fewer pages for Windows to trim out of a long session, which
  matters most on 8 GB cards. `MIMALLOC_PURGE_DELAY` and
  `MIMALLOC_PAGE_COMMIT_ON_DEMAND` still override it.

### Identity

- The log banner and the window caption say **STRADOS**; the binary still
  identifies its build through LarpCity's `LARP_BUILD` mechanism, so the log,
  the window caption and crash reports agree.
- The executable remains `larp.exe`. LarpCity documents the same choice: the
  NVIDIA profile, the packaged-folder check, the launcher scripts and mod
  loaders all look for that name.

### Not taken from VODKA

VODKA v0.7.0 contains modules LarpCity does not have (`submitahead`,
`cullfirst`, `placeline`, `drivercache`, `detile_gpu`, `renderopt`,
`mip_bias`, ...). They are not dropped in here wholesale: they are written
against VODKA's host internals, and LarpCity `main` has moved ahead in the
same files (upload arenas, heap growth, asynchronous residency, audio
ownership). Porting them is a per-module job with its own benchmarks, not a
merge. The first release takes the changes whose effect is isolated and
measurable; later ones can take the rest.

## Credits and license

STRADOS is GPL-3.0-or-later, like LarpCity and the original `larp`. See
`LICENSE`, `CREDITS.md` and the Credits section of `README.md`.

- **ST-OS** — project owner: requirements, target hardware, in-game
  validation and release direction.
- **DeepSeek V4.1 Flash Free** (DeepSeek) - AI model behind the engineering agent,
  run in **OpenCode**: the STRADOS source changes in this changelog,
  `tools/build-strados.ps1`, `tools/ab-run.ps1`, `tools/benchmark-report.ps1`,
  the performance notes and the repository setup.

- LarpCity — https://github.com/larpcity/larp (the base of this fork)
- VODKA by skuza — https://github.com/skuza-oss/vodka (frame-wait spin tail,
  fat-LTO release configuration, mimalloc tuning)
- DarlingLucia — mimalloc commit tuning (`03ad2d8`, via VODKA)
- The original `larp` and VIctory authors, listed in `README.md`
