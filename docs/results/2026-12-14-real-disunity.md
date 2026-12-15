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

## With the rust-shared control, CPU, memory and disk

A second representative run the same day added `tools/one_crate`'s
control arm, `rust-shared`: the same C interface from a Rust `cdylib`
that a separate `cargo build` replaces. It also recorded each step's CPU,
the peak RSS of its largest process, Cargo lock waits, and each arm's
disk use. Same pins and machine; `scripts/workloads.sh 5` at andlang-build
`981da65` with this change. The load average at the end of each step
ranged from 5.5 to 32.5, higher than in the first run. Cargo reported no
lock wait in any step.

| Arm | Edit | Wall s, median | Wall s, fastest | CPU s, median | CPU s, least | Peak RSS MB, most | rustc compiles | Cargo started |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| rust | provider | 123.2 | 55.1 | 92.4 | 41.3 | 2682.9 | 5 | 5 of 5 |
| rust-shared | provider | 0.55 | 0.51 | 0.28 | 0.28 | 96.2 | 1 | 5 of 5 |
| andlang-static | provider | 120.9 | 25.9 | 108.5 | 41.4 | 2685.3 | 7 | 5 of 5 |
| andlang-managed | provider | **0.42** | **0.28** | **0.28** | **0.27** | **58.6** | **0** | **0 of 5** |
| rust | caller | 92.9 | 24.8 | 140.5 | 40.1 | 2680.8 | 2 | 5 of 5 |
| rust-shared | caller | 260.0 | 25.1 | 106.1 | 40.2 | 2620.7 | 2 | 5 of 5 |
| andlang-static | caller | 25.8 | 24.1 | 40.1 | 39.1 | 2658.7 | 2 | 5 of 5 |
| andlang-managed | caller | 157.4 | 26.5 | 135.1 | 40.5 | 2780.6 | 2 | 5 of 5 |

Cold builds, single runs: 427.7 s for rust, 291.5 s for rust-shared,
678.6 s for andlang-static and 400.6 s for andlang-managed, with 135 to 138
rustc compiles each.

Disk, MB allocated, each hard-linked file counted once:

| Arm | When | target/ | Provider | Andlang store | Total |
|---|---|---:|---:|---:|---:|
| rust | after the cold build | 1767.02 | 0.00 | 0.00 | 1767.02 |
| rust-shared | after the cold build | 1768.14 | 1.28 | 0.00 | 1769.42 |
| andlang-static | after the cold build | 1786.64 | 0.05 | 0.03 | 1786.73 |
| andlang-managed | after the cold build | 1837.34 | 0.05 | 0.05 | 1837.45 |
| rust | after the last edit | 1767.02 | 0.00 | 0.00 | 1767.02 |
| rust-shared | after the last edit | 1783.08 | 1.28 | 0.00 | 1784.36 |
| andlang-static | after the last edit | 1800.98 | 0.05 | 0.06 | 1801.10 |
| andlang-managed | after the last edit | 1805.24 | 0.05 | 0.09 | 1805.39 |

A Linux smoke run of the same four arms (one edit of each kind, `rust:1`
container on the same Mac, load 1.6 to 2.0) passed every step with the
same compile counts. A provider edit took 29.2 s for rust, 0.27 s for
rust-shared, 28.2 s for andlang-static and 1.13 s for andlang-managed;
its disk use was 1.91 to 1.92 GB per arm. These are single samples.

What this run adds:

- **The gain is the boundary's, as `tools/one_crate` found.** A provider
  edit behind a replaceable library costs about the same whether rustc or
  Andlang builds it: 0.28 s of CPU in both shared arms, 0.55 s and 0.42 s
  of wall time at the median. Rust's in-place edit took 41.3 s of CPU at
  the least, about 150 times as much, and 92.4 s at the median.
  What managed mode adds over the Rust control here is that it starts no
  Cargo at all, and its largest process peaks at 58.6 MB rather than 96 MB.
- **Memory.** Every step that runs rustc peaks at 2.6 to 2.8 GB, set by
  rustc compiling the renderer. Neither shared arm runs it on a provider
  edit.
- **Disk.** The arms are within 4% of one another. Cargo's `target/` is
  1.77 to 1.84 GB in every arm; the Andlang store for this one small
  library is under 0.1 MB, and the Rust provider's own target directory
  1.3 MB.
- **The static arm's slow caller edits did not recur.** In the first run
  it never edited the caller faster than 49.9 s. Here its fastest is
  24.1 s, beside 24.8 s for Rust, so that was load and not the arm.
- **Caller edits** cost the same everywhere when the machine allowed:
  39 to 41 s of CPU at the least, 2 compiles. Their medians differ by up
  to 10 times in wall time, which tracks the load; the CPU minimums do
  not.

## Bytes written per step, smoke, 15 December 2026

Added after the runs above, at the smoke level: one edit of each kind
per arm, on the same Mac (M4 Max, 16 cores), load average 10 to 19,
andlang-build `fdafee2` with the change that adds the measurement,
compiler `827bcbf6`, real-disunity `57e96002a`, rustc 1.99.1. Bytes
written are defined in `workloads.md`: files left modified under the
arm's `target/`, provider and store, each inode once.

| Arm | Cold | Provider edit | Caller edit |
|---|---:|---:|---:|
| rust | 1763.03 MB | 649.06 MB | 612.43 MB |
| rust-shared | 1765.33 MB | 1.22 MB | 612.59 MB |
| andlang-static | 1764.39 MB | 650.39 MB | 612.64 MB |
| andlang-managed | 1768.56 MB | 0.05 MB | 615.94 MB |

A provider edit in managed mode writes 0.05 MB, where the provider
library and its launch manifest go. In `rust` and `andlang-static` it
writes about 650 MB. I did not break that down by file. A caller edit
writes about 612 MB in every arm, so the boundary does not change it.
These are one run each and say nothing
about spread, but the four arms' cold totals agree within 6 MB, and each
is just under the 1.80 GB the arm's directories hold afterwards.

The same smoke run on CI's Ubuntu runner, in this change's
[workloads job](https://github.com/acoliver/andlang-build/actions/runs/49461981843),
on an AMD EPYC 7763 with 4 cores, at load average 2.2 or less:

| Arm | Cold | Provider edit | Caller edit |
|---|---:|---:|---:|
| rust | 1919.20 MB | 787.48 MB | 608.09 MB |
| rust-shared | 1931.42 MB | 8.25 MB | 607.82 MB |
| andlang-static | 1923.84 MB | 792.09 MB | 608.02 MB |
| andlang-managed | 1927.67 MB | 0.09 MB | 611.09 MB |

The pattern is the macOS one. A provider edit writes under 0.1 MB in
managed mode, and about 790 MB in `rust` and `andlang-static`.

## Bytes written per step, representative, 15 December 2026

Five edits of each kind per arm, on the reference Mac (M4 Max, 16 cores,
128 GiB), load average 4.9 to 51.6 over the run. Pins: compiler
`827bcbf6`, real-disunity `57e96002a`, rustc 1.99.1. The log names
andlang-build `f97c11d`, the commit checked out when the script printed
its pins. It differs from `b53fdfa`, which added this measure, only in
`.github/workflows/windows.yml`, so the tools and the harness are the
same.

| Arm | Cold | Provider edits, 5 | Caller edits, 5 |
|---|---:|---|---|
| rust | 1763.03 MB | 649.06 MB each | 612.43 MB each |
| rust-shared | 1765.33 MB | 1.22 MB each | 612.59 MB each |
| andlang-static | 1764.39 MB | 650.39 MB, then 650.37 MB four times | 612.64 MB each |
| andlang-managed | 1768.56 MB | 0.05 MB, then 0.01 MB four times | 615.94 MB each |

Bytes written are the same from edit to edit, unlike wall time. Over the
same steps, the managed arm's provider edits ranged from 0.30 s to 26 s
of wall time, and the caller edits in `andlang-static` from 84 s to
883 s. So for comparing the arms on a loaded machine, bytes written and
rustc compiles are steadier measures than wall time. The cold builds
wrote the same as in the smoke run, to the hundredth of a megabyte.

The other figures from this run (wall, CPU, peak RSS, compiles) agree in
direction with the 14 December run above. The CPU medians for provider
edits were 108.3 s for `rust`, 0.30 s for `rust-shared`, 99.4 s for
`andlang-static` and 0.34 s for `andlang-managed`. Their wall times are
less useful at this load.

## Not measured here
- **Linux and Windows** representative runs. CI runs the smoke level on
  macOS and Ubuntu.
