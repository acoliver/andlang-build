# Results index

For acoliver/andlang#24: "Keep one reproducible results index linked from
the roadmap, with explicit status per command, platform and workload."
Each result file gives its pins, machine, load and the command that made
it. Per-command status is in the Cargo-equivalence table,
[`../design/cargo-matrix.md`](../design/cargo-matrix.md), which CI checks
against the tests it cites.

`scripts/conformance.sh` checks this index too: every file in this
directory is listed, every link and script named here exists, and every
status is one of those below.

## Status

- **representative:** five or more samples of each case on a documented
  machine, with the load recorded.
- **smoke:** fewer samples, or CI's single runs: the case builds, passes
  and sees its edits, but its times are not comparisons.
- **checked:** a pass/fail suite with no published numbers.
- **not run:** possible on that platform, not done yet.
- **unsupported:** the platform cannot run it yet; the reason is given.

Platforms: macOS arm64 (the development Mac and GitHub's `macos-latest`),
Linux x86_64 (GitHub's `ubuntu-latest`), Linux aarch64 (a `rust:1`
container on the development Mac), Windows x64 (GitHub's
`windows-latest`, MinGW-w64 GCC).

## Measured workloads

| Workload | Command | macOS arm64 | Linux x86_64 | Linux aarch64 | Windows x64 |
|---|---|---|---|---|---|
| Self-build: cold, warm, edits, interface edit | `scripts/scenarios.sh 5` | representative: [2026-12-13](2026-12-13-scenarios.md) | smoke: every CI run, 2 runs | representative: [2026-12-13](2026-12-13-scenarios.md) | not run |
| Self-build: bytes written per scenario | `scripts/scenarios.sh 2` | smoke: [2026-12-13](2026-12-13-scenarios.md#bytes-written), 2 runs | smoke: every CI run | not run | not run |
| Mid-stack replacement in real-disunity, four arms | `scripts/workloads.sh 5` | representative: [2026-12-14](2026-12-14-real-disunity.md) | smoke: `workloads` workflow | smoke: [2026-12-14](2026-12-14-real-disunity.md) | not run: the script is POSIX shell; the `windows` workflow checks managed mode with a small fixture |
| [GPUI `Rgba::blend`](../design/workloads.md#smoke-workload-gpui), 257 cases through the adapter | `scripts/gpui-smoke.sh` | unsupported: Linux shared library and linker flags | smoke: [Linux run](https://github.com/acoliver/andlang-build/actions/runs/50105426191) | not run | unsupported: Linux shared library and linker flags |
| Cargo provider reuse after review: cold, warm and Andlang edits, ordinary against reviewed | `tests/cargo/bench/run.sh` after `scripts/cargo.sh` | representative, at load 29 to 33: [2026-12-14](cargo-review.md#macos-14-december-2026) | representative: [2026-12-09](cargo-review.md) | not run | not run: the script is POSIX shell |
| 20 concurrent worktrees | `scripts/worktrees.sh 20` | smoke: [2026-12-07](2026-12-07-worktrees.md), single runs; every CI run | smoke: every CI run; one recorded in [2026-12-07](2026-12-07-worktrees.md) | not run | not run |
| Startup, installed sizes, loaded components | `scripts/measure.sh 100` | representative: [2026-12-12](2026-12-12-startup.md) | not run | representative: [2026-12-12](2026-12-12-startup.md) | not run |
| Release evidence: the representative runs at a release's pins, on the reference machines | none yet | not run | not run | not run | not run |

The [release workflow](../releases.md) builds and checks native packages
on Linux x86_64, macOS arm64 and Windows x64. It extracts each package
to another path, runs hello and checks for a link hit on the next build.
The [package checks](https://github.com/acoliver/andlang-build/actions/runs/50798533018)
passed. We still need representative runs at the release's pins on the
[reference machines](../design/reference-machines.md).

## Checks

These are pass/fail suites. Each runs in CI on macOS arm64 and Linux
x86_64 for every pull request, and status there is **checked**. The
[Windows x64 job](https://github.com/acoliver/andlang-build/actions/runs/50737831650/job/156565982787)
runs the Andlang programs for **Incremental against clean**, **Variants**
and **Faults** directly. It also checks installation, compiler rebuilds,
store isolation between users and eight concurrent Cargo checkouts.
PowerShell fixtures cover [part of the Cargo suite](../design/reference-machines.md#windows-x64),
including export and managed mode. The 20-worktree run above remains
untested on Windows.

| Suite | What it holds | Script |
|---|---|---|
| Incremental against clean | each edit matches a clean build, runs no more than it needs, and gives the answer the test expects | `scripts/incremental.sh` |
| First result | a two-package application built in two directories through one store, a private edit, a deleted view rebuilt from the store, a reverted edit, a clean-store oracle | `scripts/first-result.sh` |
| Variants | one store for two repositories; variants by flags, CPU, toolchain, environment and SDK, each explained, and a revert taken from the store | `scripts/variants.sh` |
| Faults | builds killed at 12 points, a killed linker, damaged and moved stores | `scripts/faults.sh` |
| Disk full | a store on a small volume filled while a build runs | `scripts/diskfull.sh` |
| Dependency graphs | diamonds, two versions, 500 callers | `scripts/graphs.sh` |
| CLI | every command, its options and its failures | `scripts/cli.sh` |
| CLI conformance and this index | table-driven records, the Cargo-equivalence table, this index | `scripts/conformance.sh` |
| Generated sources | root package generation and reuse | `scripts/generated.sh` |
| External drivers | action recipes with Ninja, Make and CMake where installed | `scripts/drivers.sh` |
| Cargo comparison | equivalent fixtures run through Andlang and Cargo | `scripts/compare.sh` |
| Cargo providers, export and managed mode | Rust dependencies, Cargo crates from Andlang libraries, the managed edit loop | `scripts/cargo.sh` |
| Self-host | the complete toolchain rebuilt twice through the installed dispatcher | `scripts/self-host.sh` |
| Package tests | unit tests of every package | `scripts/test.sh` |
