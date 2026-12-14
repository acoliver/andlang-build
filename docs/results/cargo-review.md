# Cargo provider reuse, 9 December 2026

Run `scripts/cargo.sh` and then `tests/cargo/bench/run.sh` from the root.
The latter downloads the locked registry dependencies if needed. It
approves only its temporary benchmark fixtures. Keep real approvals
fixed after [reviewing the host code](../design/cargo.md#reuse-after-reviewing-host-code).

Linux x86-64, Cargo 1.100.1, release driver and debug applications.
Both policies use the same driver. Each starts with an empty build store
and an already populated Cargo registry. Cold is one run. Warm and edit
are medians of five runs each, using the driver's total elapsed time.
Each edit changes a private Andlang string. Store size is allocated KiB
after the cold build and after all edits, including retained scratch.
It excludes external registry storage and transient peak space.

The generator reads a declared sibling file. The second fixture uses
serde derive. The larger fixture exercises serde, serde_json, clap derive
and Tokio from [LLxprt's dependency mix](https://github.com/vybestack/llxprt-code-rs/blob/main/Cargo.toml).
It represents a CLI subset. Transport, TLS and the full application
remain unmeasured.

| Graph | Policy | Cold ms | Warm ms | Edit ms | Cold store KiB | Final store KiB | Cold Cargo / rustc launches | Cold non-fresh artifacts |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| script | ordinary | 1037 | 179.2 | 475.8 | 63208 | 93648 | 4 / 10 | 3 |
| script | reviewed | 1077 | 3.1 | 301.6 | 30388 | 60828 | 4 / 10 | 3 |
| serde | ordinary | 3112 | 183.0 | 475.2 | 104244 | 133004 | 4 / 26 | 12 |
| serde | reviewed | 3248 | 3.0 | 295.0 | 29752 | 58512 | 4 / 26 | 12 |
| large | ordinary | 4517 | 384.2 | 1024.2 | 279904 | 390944 | 4 / 49 | 34 |
| large | reviewed | 4447 | 3.1 | 595.7 | 81856 | 192896 | 4 / 49 | 34 |

On every warm and edit run the ordinary policy started three Cargo and
two rustc commands. Reviewed hits started zero. Both policies reported
zero new Rust compilations on these runs. The wrappers count commands
found through PATH, including version probes. Compilation counts use
Cargo's public compiler-artifact messages with fresh=false. Wrappers
also copy the messages for counting, so these are indicative timings.

The smaller settled store under review comes from removing its temporary
Cargo target. A changed data input that misses the cache pays for the
whole Rust graph again. A source, feature or lock edit expires approval.
Ordinary Cargo remains useful during active Rust development and for
graphs that inspect system libraries, network state or undeclared files.

The separate concurrency check starts two copies of a generator project
against an empty shared store. It requires one Cargo build, correct output
in both copies and zero Rust launches on subsequent hits. It also changes
the environment and simulates a changed rustc version. The provider suite
checks a clean rebuild, omitted inputs, checkout paths and racing edits.
For broader automatic coverage, a next step is to constrain host code
reads and record those dependencies on supported platforms.

## macOS, 14 December 2026

The same script, after merging main into this change and removing the
input re-check on cache hits, on an Apple M4 Max (16 cores, 128 GiB,
macOS 26.4). The load average was 29 to 33 throughout, from other work
on the machine, so these times are higher than an idle machine would
give. Same columns as above.

| Graph | Policy | Cold ms | Warm ms | Edit ms | Cold store KiB | Final store KiB | Cold Cargo / rustc launches | Cold non-fresh artifacts |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| script | ordinary | 2711 | 234.6 | 452.8 | 61548 | 70248 | 4 / 10 | 3 |
| script | reviewed | 1237 | 21.1 | 231.6 | 20384 | 29084 | 4 / 10 | 3 |
| serde | ordinary | 4873 | 249.4 | 462.2 | 88904 | 97724 | 4 / 26 | 12 |
| serde | reviewed | 3995 | 21.8 | 234.0 | 20684 | 29504 | 4 / 26 | 12 |
| large | ordinary | 4266 | 385.6 | 643.1 | 250408 | 290708 | 4 / 49 | 34 |
| large | reviewed | 4918 | 33.3 | 353.0 | 51880 | 92180 | 4 / 49 | 34 |

As on Linux, every reviewed warm and edit run started no Cargo and no
rustc, and the ordinary policy started three Cargo and two rustc
commands each time. Reviewed warm builds took 21 to 33 ms here against
3.1 ms on Linux. This run does not show where the difference goes; the
load is one candidate, and the per-step trace was removed with the
temporary directory.

