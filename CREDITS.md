# STRADOS credits

STRADOS is a performance fork of LarpCity. This file records who did what, so
the work is attributable and the upstream projects keep the credit they are
due.

## Project

- **ST-OS** ([github.com/ST-OS](https://github.com/ST-OS)) — project owner:
  requirements, target machine and hardware, in-game validation, release
  direction.

## Engineering

- **DeepSeek V4.1 Flash Free** (DeepSeek) - the AI model behind the engineering
  agent. The agent ran in **OpenCode** (the coding-agent harness) and produced
  the STRADOS source changes and the work around them:
  - compared LarpCity `main` with VODKA v0.7.0 at source level and selected the
    changes that were safe to carry over;
  - ported VODKA's 1.5 ms frame-wait spin tail into LarpCity's frame clock and
    added the `LARP_SPIN_WAIT` opt-out;
  - changed the release profile to fat LTO with `codegen-units = 1`;
  - added the `x86-64-v3` release script (`tools/build-strados.ps1`) and the
    mimalloc commit tuning;
  - wrote the A/B runner (`tools/ab-run.ps1`), the log benchmark
    (`tools/benchmark-report.ps1`) and the performance notes;
  - built and smoke-tested the release binary, and set up the repository,
    changelog and documentation.

## Upstream and prior art

- **LarpCity** — [github.com/larpcity/larp](https://github.com/larpcity/larp):
  the base of this fork, and the project that made the layer run this title.
- **VODKA** by **skuza** — [github.com/skuza-oss/vodka](https://github.com/skuza-oss/vodka):
  the 1.5 ms frame-wait spin tail, the fat-LTO release configuration and the
  mimalloc tuning carried into STRADOS. VODKA's own changelog credits
  **DarlingLucia** (`03ad2d8`, MiniXS v2.1) for the mimalloc options.
- **VIctory** and the original **`larp`** (`CNF-Larp`) — the lineage LarpCity
  documents in its README; the original authors are listed there.
- The LarpCity contributors whose fixes, tests and documentation remain in
  this tree. The full commit history is preserved in this repository.

## License

STRADOS is distributed under **GPL-3.0-or-later**, the license of LarpCity and
the original `larp`. See `LICENSE`. No game files, assets, saves or
proprietary SDK binaries are included.
