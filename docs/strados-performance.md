# STRADOS performance notes

This is how STRADOS is measured, what the first release changes, and what the
machine has to look like for a comparison to mean anything. The numbers from
the development machine, including the frame-wait benchmark, are in
[measured-results.md](measured-results.md).

## What the first release changes

| Change | Where | What it should move |
|---|---|---|
| Frame wait sleeps to `deadline - 1.5 ms`, then spins (VODKA v0.7.0) | `crates/larp-gpu/src/frame.rs` | Present spacing at a capped frame rate: fewer late frames, lower p95/p99 frame time |
| Fat LTO instead of thin LTO (VODKA v0.7.0 release profile) | `Cargo.toml` | CPU-side frame preparation: title calls cross `larp-hle` → `larp-gpu` and can now inline across that line |
| `codegen-units = 1` | `Cargo.toml` | Same; no pre-LTO partition boundaries are left to respect |
| `target-cpu=x86-64-v3` | `tools/build-strados.ps1` | AVX2/FMA/BMI2 in the layer's own hot loops, hashing, copies and math |
| mimalloc purge 200 ms + commit-on-demand (VODKA, DarlingLucia) | `apps/larp/src/main.rs` | Commit charge and paging in long sessions, most visible on 8 GB cards |

What it does **not** do: rename `larp.exe`, change `LARP_*` variables, replace
the settings format, or change the renderer. A frame that is GPU-bound stays
GPU-bound. STRADOS targets the CPU-side part of the frame, the wait between
frames, and memory pressure.

## How to measure

Two scenes, because they answer different questions:

1. **CPU scene** — a dense city street with traffic and NPCs, camera moving at
   walking speed. This is where LTO, `x86-64-v3` and the descriptor/heap paths
   show up.
2. **GPU scene** — a vista or a fast drive. This is where the 3060 Ti is at
   95–100% and the layer can only help with pacing and 1% lows.

Protocol:

1. Boot the game once per build to compile or load shaders, then quit. Do not
   benchmark a cold shader cache.
2. Start the same save at the same point, with the same `settings.ini` and the
   same launch script (`series-s` for 8 GB cards).
3. Record 10 minutes per scene per build, no menu, no overlay toggling.
4. Run each build three times and compare medians. The log line every ~5 s is
   the unit of measurement, not a single number at the end.
5. Interleave builds (A, B, A, B, A, B) so a driver or thermal drift does not
   land entirely on one side.

Then:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\benchmark-report.ps1 `
  -Baseline baseline.log -Log strados.log
```

The report prints, per run:

- **MedianFps / MeanFps** — the headline number.
- **LowFps** (10th percentile of the 5-second windows) and **MinFps** — what
  the player feels in a busy street, not the average.
- **MedianP95Ms / MedianP99Ms** — the per-window "times between presents"
  tail, which is where a pacing change shows up even when average FPS is flat.
- **MedianDraws / MedianBusy** — a sanity check that both runs rendered the
  same scene. If draws differ by more than a few percent, the runs are not
  comparable.

## Machine checklist before a comparison

The repository cannot fix these, but they decide whether a 3% change is
visible at all:

- **NVIDIA shader heap 2048 MiB** for `larp.exe`:
  `bin\larp.exe nv-profile --mb 2048` (Administrator). Verify with
  `bin\larp.exe nv-profile`, which should name the Larp (shader heap) profile.
- **Pagefile**: a 64 GB machine with a 4 GB pagefile will page out committed
  game and layer memory under pressure. System-managed, or a fixed 16–32 GB on
  the game drive, removes that variable. Check with:
  `Get-CimInstance Win32_PageFileUsage | Select-Object Name, AllocatedBaseSize, CurrentUsage`
- **Power plan**: High performance or Ultimate, and the NVIDIA control panel
  power mode at "Prefer maximum performance", for the duration of the runs.
- **VBS / Memory Integrity**: leave it as the player would have it, but keep it
  the same for both builds.
- **Driver**: same version for both builds. Record it in the run notes.
- **Temperatures**: a 3060 Ti that reaches 83 °C downclocks; runs 1 and 3 are
  then not comparable. Log the GPU clock or keep the case cool.

## Reading a result honestly

- A change in **median FPS** of under ~3% on this hardware is inside run-to-run
  noise unless three interleaved pairs agree.
- A change in **p95/p99 frame time** of 5–15% at a capped frame rate is the
  expected shape of the spin-tail change, and it can show up with no median FPS
  change at all.
- A **GPU-bound scene** moving by 20% after a build-flag change is almost
  certainly thermal or background-load noise, not the flags.
- If **MedianDraws** differ, stop: the scene differed.
