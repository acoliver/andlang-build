# Build scenarios on andlang-build's own source, 2026-12-13

For the measurement protocol of acoliver/andlang#24: "For cold, warm no-op,
private provider edit, caller edit, public interface edit, dependency
update, test, release, clean CI and restored CI, publish the exact source
pins, compiler/tool versions, flags, debug settings, cache state, hardware,
load and reproduction commands."

Made with `scripts/scenarios.sh 5` (`tests/scenarios`). The workload is a
copy of andlang-build's own source: the program and six libraries, about
20,000 lines in 40 files, built in debug mode unless the row says release.

## Pins and machines

| | macOS | Linux |
|---|---|---|
| andlang-build | `fb5ab87` | `fb5ab87` |
| compiler | `fe431781` | `fe431781` |
| C compiler | Apple clang 17.0.0 | GCC 14.2.0 (Debian 13) |
| machine | Apple M4 Max, 16 cores, 128 GiB | Docker on the same Mac: Linux 6.12 aarch64, 16 cores, 7 GiB |
| load average | 20.2 before, 23.4 after | 2.4 before, 4.0 inside the VM; the host's was 18 to 29 |

The Mac is in use by other work, as development machines are. The times
below are what a developer on a busy machine sees, not a lower bound.

## How a scenario is measured

Each scenario runs 5 times:

- **Wall time** is from starting andlang-build to its exit.
- **CPU time and peak memory** come from `wait4`: andlang-build's own, plus
  every process it waited for (the compiler, the C compiler and the linker).
- **Actions** are counted from the build's record (`build.json`), along with
  the time of each phase and how long actions waited for a job slot, summed
  over actions.
- **Physical bytes** of the store and the workload's views are counted with
  each file once, however many links it has.

Each edit is different in each run, so no run is a store hit. Each edit
changes code the program reaches: a branch that never fires, comparing
against a number that changes with the run. A first version used edits
the compiler drops (`const _ = N`, unused functions). Only the first run of
each changed the C, and only because the inserted line moved the line
numbers in the panic locations below it; later runs measured `emit-c`
alone. The program now fails if an edit's build compiles no C. Putting
`const _ = N` back makes it fail on the second run.

## macOS

| Scenario | Wall ms, median | Wall ms, range | CPU ms, median | Peak RSS MB | Last run: built / from store | emit-c ms | cc-compile ms | link ms | Queue ms, summed | Store and views MB after |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| cold (clean CI) | 2725.89 | 2696.28 to 2766.84 | 16080.70 | 192.3 | 64 / 0 | 1132.65 | 1395.15 | 55.74 | 34824.08 | 22.9 |
| warm no-op | 76.11 | 74.34 to 99.33 | 72.33 | 15.5 | 0 / 64 | 0.00 | 20.02 | 0.00 | 646.66 | 23.0 |
| restored CI | 83.48 | 82.94 to 89.98 | 74.12 | 15.5 | 0 / 64 | 0.00 | 21.22 | 0.00 | 699.13 | 23.0 |
| private body edit in a dependency (`toml`) | 1560.69 | 1550.63 to 1602.10 | 1627.14 | 86.2 | 3 / 61 | 1125.27 | 315.49 | 57.45 | 652.89 | 36.8 |
| body edit in the program | 1648.86 | 1633.77 to 1935.48 | 1731.39 | 191.0 | 3 / 61 | 1117.88 | 411.01 | 56.08 | 709.59 | 55.9 |
| public interface edit in a dependency (`json`) | 2726.40 | 2697.20 to 2753.56 | 16011.33 | 191.5 | 64 / 0 | 1122.49 | 1492.96 | 57.28 | 37102.80 | 133.6 |
| dependency update (`sha256` version) | 1354.26 | 1330.94 to 1358.48 | 1405.21 | 78.0 | 3 / 61 | 1129.21 | 98.88 | 56.88 | 645.73 | 145.3 |
| body edit in `json`, then its tests | 802.45 | 795.31 to 816.83 | 552.79 | 101.3 | 3 / 0 | 62.85 | 389.04 | 35.17 | 2.04 | 149.7 |
| release, first in a debug store | 2704.54 | 2661.93 to 2744.76 | 14877.13 | 116.7 | 64 / 0 | 1136.73 | 1459.54 | 55.56 | 36391.26 | 310.6 |

Peak physical bytes of store and views: 310.6 MB. After the runs, the
store and views held 151.7 MB, and `cache gc --grace-seconds 0` with the
default policy removed nothing, since that is under the default cap.

## Linux

| Scenario | Wall ms, median | Wall ms, range | CPU ms, median | Peak RSS MB | Last run: built / from store | emit-c ms | cc-compile ms | link ms | Queue ms, summed | Store and views MB after |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| cold (clean CI) | 4984.97 | 4925.01 to 5104.67 | 22545.74 | 91.0 | 64 / 0 | 2491.93 | 1795.88 | 144.35 | 39783.37 | 33.5 |
| warm no-op | 35.62 | 35.50 to 35.95 | 35.57 | 3.3 | 0 / 64 | 0.00 | 1.39 | 0.00 | 47.06 | 33.6 |
| restored CI | 36.67 | 36.46 to 37.81 | 34.18 | 3.0 | 0 / 64 | 0.00 | 1.42 | 0.00 | 48.07 | 33.6 |
| private body edit in a dependency (`toml`) | 3039.19 | 3016.03 to 3123.22 | 2983.70 | 71.3 | 3 / 61 | 2486.24 | 380.06 | 144.73 | 52.76 | 76.7 |
| body edit in the program | 3271.15 | 3220.84 to 3304.54 | 3202.54 | 87.9 | 3 / 61 | 2525.71 | 559.36 | 146.42 | 75.65 | 125.2 |
| public interface edit in a dependency (`json`) | 4485.45 | 4432.19 to 4658.57 | 22620.79 | 91.0 | 64 / 0 | 2488.14 | 1811.89 | 150.78 | 40677.98 | 196.8 |
| dependency update (`sha256` version) | 2807.93 | 2738.33 to 2838.60 | 2739.66 | 68.1 | 3 / 61 | 2514.11 | 118.28 | 145.18 | 54.20 | 237.5 |
| body edit in `json`, then its tests | 654.86 | 649.97 to 663.91 | 642.18 | 77.6 | 3 / 0 | 143.01 | 486.76 | 16.75 | 0.64 | 243.8 |
| release, first in a debug store | 5557.70 | 5524.97 to 5572.50 | 36724.04 | 116.1 | 64 / 0 | 2506.96 | 2819.33 | 183.64 | 68342.73 | 518.3 |

Peak physical bytes: 518.3 MB. After the runs: 254.2 MB, and collection
again removed nothing.

## What the numbers show

- **A body edit recompiles one C unit of 62.** A private edit in a
  dependency, an edit in the program and a dependency update each build
  `emit-c`, one unit and the link, and take everything else from the store.
- **`emit-c` is most of an edit's time.** It is one action for the whole
  program: 1.1 s of a 1.4 to 1.6 s edit on macOS, and 2.5 s of 2.8 to 3.3 s
  on Linux. Per-package `emit-c` is the change that would shrink it.
- **A public interface edit costs as much as a cold build.** Adding a
  public function to `json` and calling it from the program changes 51 of
  the 62 units. 42 of those 51 differ only in the numbers of generic
  instances (`List_drop_g1277` became `_g1278`), which follow table order.
  The other 11 units are unchanged but are recompiled anyway, because each
  includes `common.h`, which changed. The numbering is acoliver/andlang#31,
  accepted for v0.3. Until then, this row is the cold row.
- **A warm no-op and a restored CI job take under 0.1 s.** A fresh checkout
  in another directory with a copied store builds nothing.
- **Release from a debug store is a cold build.** Nothing is shared between
  profiles, since every action's key holds the profile.

## Reproducing

```sh
scripts/bootstrap.sh
scripts/scenarios.sh 5
```

The script prints the pins, the machine and the load, then the table.
CI runs it with two runs per PR (`scripts/scenarios.sh 2`), so the
program and its check that each edit compiles some C keep working. The
numbers above are from local runs.
The Linux run used the `rust:1` image with the repository copied in, as
the other Linux checks here do.

## Bytes written

Added after the runs above. Each build record now has `bytes_written`,
and the table a "MB written" column:

- **`scratch`:** the files tools left in their work directories,
  counted when the directory is removed. Inputs hard-linked in from the
  store are not counted.
- **`store`:** bytes copied into the store, and its result records.
- **`views`:** view files that had to be copied because a link was not
  possible.

Not counted: bytes a tool writes and removes itself, Cargo's own target
directory, and the build record itself. `tests/cli` section 7 checks that
a cold build writes each output once in scratch and once into the store,
and that a warm build writes nothing. With `discard` not counting, that
check fails.

One macOS run of `scripts/scenarios.sh 2` at `andlang-build` with these
changes, compiler `827bcbf6` (load average 7 to 8 on 16 cores):

| Scenario | Built / from store | MB written, median |
|---|---:|---:|
| cold (clean CI) | 64 / 0 | 43.0 |
| warm no-op | 0 / 64 | 0.0 |
| restored CI | 0 / 64 | 0.0 |
| private body edit in a dependency (`toml`) | 3 / 61 | 22.3 |
| body edit in the program | 3 / 61 | 27.7 |
| public interface edit in a dependency (`json`) | 64 / 0 | 43.0 |
| dependency update (`sha256` version) | 3 / 61 | 21.8 |
| body edit in `json`, then its tests | 3 / 0 | 1.7 |
| release, first in a debug store | 64 / 0 | 41.2 |

A body edit runs 3 of 64 actions but writes about half of what a cold
build writes. `emit-c` writes the whole program's C, about 9 MB, each
time, and it is written twice, in scratch and into the store; the new
link is another 2.3 MB, twice. This is the same whole-program cost the
times show.

## Not measured

- **Process counts.** The actions run are counted. Each starts at least one
  process, and the processes those start, such as the C compiler's own
  stages, are not counted.
- **Concurrency.** These are single builds. The 20-worktree results are
  in `2026-12-07-worktrees.md`.
