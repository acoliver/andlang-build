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
| GPUI and personal-agent (D025) | not yet | they need non-scalar types and generics across the boundary, which the exported crate does not project yet (#22) |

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
falls on every arm alike. Each step records:

- its wall time;
- the load average;
- every crate rustc compiled, logged through `RUSTC_WRAPPER`;
- for the managed arm, whether Cargo was started at all.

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

## Found by the workload

`andlang cargo` had no way to select packages, so in a 33-package
workspace `andlang cargo test` would build and run every package's
tests. It now takes `-p NAME`, repeated, and `--lib`
(`cargo-andlang.md`).

## Not covered

- **GPUI and personal-agent,** until the exported crate projects the
  types their APIs use.
- **Windows.** The exported crate and managed mode have not been tested
  there yet.
- **The `rust-shared` control** of `tools/one_crate`, a Rust `cdylib`
  behind the same C interface. It separates what the boundary gains from
  what Andlang's compiler gains, and the kit's results already include
  it.
