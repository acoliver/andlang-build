# A mid-stack replacement in real-disunity, 2026-12-14

Representative evidence for the real-workload layer of acoliver/andlang#24:
five edits of each kind per arm. The workload, arms and checks are in
[`docs/design/workloads.md`](../design/workloads.md).

## Pins and machine

| | |
|---|---|
| andlang-build | `1c7dd24` with this change (`-p` and `--lib` for `andlang cargo`) |
| compiler | `827bcbf6` |
| real-disunity | `57e96002` |
| cargo, rustc | 1.99.1 |
| cc | Apple clang 17.0.0 |
| machine | Apple M4 Max, 16 cores, 128 GiB, macOS 26.4 |
| command | `scripts/workloads.sh 5` |

The machine was busy throughout: other work on it ran clippy and tests on
another copy of real-disunity and memory-heavy jobs. The one-minute load
average at the end of each step ranged from 4.5 to 20.8. Edits were
interleaved across arms, so each arm met similar load, but a single step
of a Cargo arm varied by up to 5 times. The fastest of the five is given
beside the median, since load only ever adds time.

## Results

| Arm | Edit | Wall s, median | Wall s, fastest | Wall s, slowest | rustc compiles | Cargo started |
|---|---|---:|---:|---:|---:|---:|
| rust | cold | 194.7 | one run | | 135 | 1 of 1 |
| andlang-static | cold | 148.3 | one run | | 137 | 1 of 1 |
| andlang-managed | cold | 184.4 | one run | | 137 | 1 of 1 |
| rust | provider | 25.1 | 24.9 | 129.5 | 5 | 5 of 5 |
| andlang-static | provider | 89.6 | 25.4 | 153.0 | 7 | 5 of 5 |
| andlang-managed | provider | **0.30** | **0.28** | 0.55 | **0** | **0 of 5** |
| rust | caller | 24.3 | 23.7 | 88.2 | 2 | 5 of 5 |
| andlang-static | caller | 96.1 | 49.9 | 110.6 | 2 | 5 of 5 |
| andlang-managed | caller | 45.2 | 24.1 | 169.6 | 2 | 5 of 5 |

Every step of every arm passed the same 8 tests: the policy's 7 refresh
tests and the probe. Each probe showed the answer the edits so far
should give. The rustc compiles are counted from a `RUSTC_WRAPPER` log,
and were the same in every step of an arm and kind. A crate is counted
once for its library and once for its tests.

A Linux smoke run (one edit of each kind, `rust:1` container on the same
Mac, load 1.9 to 3.1) gave the same compile counts and probes: a managed
provider edit took 1.06 s against 27.2 s for Rust.

## What the numbers show

- **A private edit to the replaced policy costs 0.30 s in managed mode**,
  against 25.1 s for the same edit to the Rust policy, about 84 times
  less. In all five managed edits, rustc compiled nothing and Cargo was
  not started. The rest of the workspace (the renderer and the crates
  below and beside the policy) stayed as it was, and the probe saw each
  edit through the unchanged test executables. The managed times also
  barely moved with load, since they start no compiler.
- **Linking statically saves nothing on a provider edit**, as
  `tools/one_crate` found. The exported crate changes, so Cargo
  recompiles it, render-shadow, the renderer and the probe: 7 compiles
  against Rust's 5. The two extra are the exported crate and its build
  script. The fastest static edit, 25.4 s, matches the fastest Rust one,
  24.9 s. Static mode is for building with plain Cargo, not for the edit
  loop.
- **Caller edits compile the same 2 crates in every arm.** The fastest
  times, 23.7 s for Rust and 24.1 s managed, agree; the medians differ by
  load. The static arm never ran a caller edit faster than 49.9 s, against
  23.7 s and 24.1 s for the others, though it compiles the same crates.
  This run cannot explain that; its spread overlaps the others under this
  load, and a run on a quiet machine is needed to tell.
- **Cold builds** are single runs under load. The Andlang arms compile 2
  more crates, the exported crate and its build script, and build the
  Andlang library once.

The `tools/one_crate` kit measured this replacement on 2026-12-06 with a
hand-written build script, on the reference Mac at load average 5.6 to
23.6. It found 0.94 s per provider edit through a shared library against
11 to 12 s for Rust (`docs/design/rust-interop.md` §8 in the compiler
repository). The kit built the renderer but ran only the policy's and
the probe's tests, and its shared-library step included Cargo's
freshness check, which managed mode skips here. Both show the same
direction; this run's ratio is larger.

An earlier run on the same day also ran render-scene's GPU tests in every
step. They add about 3 s to each step, so its managed provider edits took
3.6 s median against Rust's 61.8 s, under heavier load. It is superseded
by the run above, whose command CI can repeat without a GPU.

## Not measured here

- **Bytes and memory.** `target/` sizes, bytes written and peak memory
  are not recorded per step yet.
- **The `rust-shared` control,** a Rust `cdylib` behind the same C
  interface, which separates the boundary's gain from the compiler's. The
  kit's results include it: 0.83 s against Andlang's 0.94 s.
- **Linux and Windows** representative runs. CI runs the smoke level on
  macOS and Ubuntu.
