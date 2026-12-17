# Real workloads

For the "Real workloads" layer of acoliver/andlang#24: "Use self-build,
a substantive mid-stack real-disunity replacement and D025 compatibility
workloads as available. Retain unchanged callers and siblings.
Distinguish smoke, representative and release evidence."

## What exists

| Workload | Where | What it measures |
|---|---|---|
| Self-build | `tests/scenarios` | andlang-build's own seven packages through every scenario of the measurement protocol |
| Mid-stack replacement in real-disunity | `tests/workloads` | one Rust policy replaced by Andlang inside a real Rust workspace, with the crates around it unchanged |
| GPUI edit-loop smoke (D025) | [smoke replay](https://github.com/acoliver/andlang/issues/17#issuecomment-7452385905) | a private edit to `Rgba::blend` through a handwritten adapter, outside `scripts/workloads.sh` |

## The real-disunity replacement

[real-disunity](https://github.com/acoliver/real-disunity), at
`57e96002`, is a Rust workspace of 33 packages. The workload replaces
the cascade refresh policy of its `render-shadow` crate
(`crates/render-shadow/src/refresh.rs`). `render-shadow` sits in the
middle of the stack: it uses Rust crates below it, and the renderer
crate, `render-scene`, depends on it. The other 32 packages stay as they
are.

The policy comes from the compiler repository's
[`tools/one_crate`](https://github.com/acoliver/andlang/tree/main/tools/one_crate),
which measured the same replacement with a hand-written Cargo build
script. Here the replacement goes through the build tools:

- `tests/workloads/policy` is an Andlang library package with two
  exported functions. It is the kit's `policy.and`, with `bool` where the
  Rust policy has one, since the exported crate projects `bool`.
- `andlang package --for cargo` exports it as the crate `policy`. The
  render-shadow crate depends on it under the name `policy_sys`. The
  kit's `adapter.rs` replaces the methods of `CascadeRefreshPolicy` and
  compiles unchanged against the generated crate.

### Arms

| Arm | The policy | After a policy edit |
|---|---|---|
| `rust` | the original Rust, edited in place | `cargo test` |
| `rust-shared` | `tools/one_crate`'s control: the same C interface from a Rust `cdylib`, through the kit's `policy-sys` crate | `cargo build` of the provider on its own, then `cargo test` |
| `andlang-static` | the exported crate, linked statically | `andlang package --for cargo --no-verify`, then `cargo test` |
| `andlang-managed` | the same crate in managed mode | `andlang cargo test` |

Each step tests three packages:

```
-p observer -p worldrunner-render-shadow -p worldrunner-render-scene --lib -- refresh:: revision_probe --skip gpu_
```

This builds the renderer and its tests against the policy, and runs 8
tests:

- the policy's 7 refresh tests in `render-shadow`;
- a probe test in a small `observer` crate, which prints the policy's
  answer for one input.

`render-scene` has GPU acceptance tests whose names also match
`refresh::`. They refuse to run without a real GPU adapter, which
containers and CI runners lack, so they are skipped.

A **provider edit** toggles the answer for that input, in the Rust
policy or in `policy.and`. A **caller edit** toggles a private function
in `render-scene`. A step fails the run unless:

- every step passes the same number of tests as the Rust arm's first
  build, and that build passes at least 2;
- none fails;
- the probe shows the answer the edits so far should give.

So a step that did not rebuild what it had to cannot pass. As a check,
with the static arm not exporting the crate again after a policy edit,
the run fails at that arm's first provider edit: its probe still
answers `Capture`.

The edits are interleaved across arms, so load that drifts during a run
falls on every arm alike. `rust-shared` separates what the boundary gains from what Andlang's
compiler gains. Its provider is replaced the way the managed arm's is,
but built by rustc. The difference between `rust-shared` and
`andlang-managed` is Andlang's part.

Each step records:

- its wall time, and the CPU of every process it started;
- the peak RSS of its largest process, from `wait4`;
- the load average;
- every crate rustc compiled, logged through `RUSTC_WRAPPER`;
- for the managed arm, whether Cargo was started at all;
- how often Cargo said it was waiting for a lock. Its package cache is
  shared with any other Cargo on the machine;
- the bytes it wrote, as the files under the arm's `target/`, provider
  directory and Andlang store whose modification time is at or after the
  step's tools started (after the edit), each inode once, at its length.
  This counts what is left on disk, not every write. A file written and
  removed in the step, such as a scratch object, is not counted. A file
  rewritten several times counts once. A hard link or clone of an older
  file counts nothing, since it keeps the older file's time, which is
  right: the store's views of unchanged results are links. Cargo's home
  is not included. The workload runs offline, so nothing is downloaded
  there after the cold build.

After the cold builds and after the last edit, each arm's disk use is
recorded: Cargo's `target/`, the provider directory, and the arm's own
Andlang store, as allocated blocks with each hard-linked file counted
once.

Wall time on a busy machine can be mostly waiting. In one smoke run at
load average 17 to 33, a `rust-shared` provider edit took 66 s of wall
time and 0.33 s of CPU, and a managed one 44.6 s and 0.5 s. Repeated by
hand at load 20 with a provider that had been launched before, the
managed edit took 0.26 s. One possible cause is macOS checking a new
library when it is first loaded. That is not confirmed, so the CPU column
is the figure to compare when the load is high.

Everything after setup runs offline. A step that fails, including one
killed by a signal from outside, fails the run, and `scripts/workloads.sh`
keeps the copies and each step's output. On the shared development Mac,
a SIGTERM from outside the run ended a step twice while this was
written: once a test binary, once `andlang cargo` itself. A rerun
is the remedy; a killed step is never counted.

### Evidence levels

- **Smoke:** one edit of each kind per arm. CI runs this on macOS and
  Ubuntu when the workload or the Cargo export changes, weekly, and on
  demand (`.github/workflows/workloads.yml`). It shows each arm builds,
  passes and sees each edit; its times are single samples.
- **Representative:** five or more edits of each kind, on a documented
  machine, with the load recorded (`scripts/workloads.sh 5`). Results go
  in `docs/results/`.
- **Release:** the representative run on the reference machines of
  `reference-machines.md`, at the pins of a release. Not run yet.

## Next smoke workload: GPUI

The [D025 replay](https://github.com/acoliver/andlang/issues/17#issuecomment-7452385905)
compares an edit to GPUI's `Rgba::blend` with Rust and Andlang providers
behind the same shared library interface. Check the changed result and
whether the caller binary was reused. The exporter can already project
C-layout structs and function pointers (`cargo-export.md`). This replay
uses a handwritten adapter, so it measures the edit loop only.

The replay targets Linux x86-64 and links `libavblend.so`. It uses
Rust 1.100.1, Andlang `37501b7e` and GPUI `c67328ab` with `test-support`.
Resolve the dependencies before measuring offline. The caller checks 257
blend cases and a value that alternates between `0.25` and `0.75` after
edits. The published script runs real-disunity as well.

[Compatibility](https://github.com/acoliver/andlang/issues/17#issuecomment-7453910050)
requires unchanged application and test sources in personal-agent
`183601b` (GPUI `c67328ab`) and Zed `7c643f45`. The two versions have
different `Element` traits. Neither application's API can be generated
from today's exported functions: `Entity<T>::read` borrows from `App`,
`Element` has associated state, and the application supplies callbacks
that GPUI retains. See `third_party/andlang/docs/design/rust-interop.md`
section 7.1 for the two interfaces and how to measure them.

### The first smoke run on x86-64 Linux

`scripts/gpui-smoke.sh` replays the GPUI edit loop only, and
`.github/workflows/gpui-smoke.yml` runs it on `ubuntu-latest` when the
script or workflow changes and on demand. The run
[50105426191](https://github.com/acoliver/andlang-build/actions/runs/50105426191)
(2026-12-17, PR #104) passed on a GitHub-hosted runner: AMD EPYC 9V74,
4 cores, load average 1.12 at the start, rustc and Cargo 1.100.1. The
`gtest` lockfile hash check passed. Medians over the six private edits,
next to the numbers from the original comment on the shared Linux VM:

| Provider | This run | Original comment |
|---|---:|---:|
| Andlang body in `libavblend.so` | 0.629 s | 0.585 s |
| Same ABI with a Rust shared body | 0.305 s | 0.284 s |
| Rust body inside GPUI | 12.795 s | 15.211 s |

The ordering and the size of the gap match: the caller executable hash
was unchanged across all private provider edits
(`bf4f8777...`), and no Cargo unit rebuilt during them. The inline edit
was faster here than on the original machine; both runs are on shared
EPYC hardware, so small differences are not conclusive.

## Found by the workload

`andlang cargo` had no way to select packages, so in a 33-package
workspace `andlang cargo test` would build and run every package's
tests. It now takes `-p NAME`, repeated, and `--lib`
(`cargo-andlang.md`).

## Next smoke workload: GPUI

The [D025 replay](https://github.com/acoliver/andlang/issues/17#issuecomment-7452385905)
compares an edit to GPUI's `Rgba::blend` with Rust and Andlang providers
behind the same shared library interface. Check the changed result and
whether the caller binary was reused. The exporter can already project
C-layout structs and function pointers (`cargo-export.md`). This replay
uses a handwritten adapter, so it measures the edit loop only.

The replay targets Linux x86-64 and links `libavblend.so`. It uses
Rust 1.100.1, Andlang `37501b7e` and GPUI `c67328ab` with `test-support`.
Resolve the dependencies before measuring offline. The caller checks 257
blend cases and a value that alternates between `0.25` and `0.75` after
edits. The published script runs real-disunity as well.

[Compatibility](https://github.com/acoliver/andlang/issues/17#issuecomment-7453910050)
requires unchanged application and test sources in personal-agent
`183601b` (GPUI `c67328ab`) and Zed `7c643f45`. The two versions have
different `Element` traits. Neither application's API can be generated
from today's exported functions: `Entity<T>::read` borrows from `App`,
`Element` has associated state, and the application supplies callbacks
that GPUI retains. See `third_party/andlang/docs/design/rust-interop.md`
section 7.1 for the two interfaces and how to measure them.

## Not covered

The Windows workflow checks the exported crate and managed mode with
small fixtures. It does not run the real-disunity workload.
