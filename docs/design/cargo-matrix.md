# Cargo use cases and their Andlang commands

acoliver/andlang#19 asks for "a feature matrix mapping Cargo use cases to
Andlang commands, intentional differences and tested status", and
acoliver/andlang#24 for "a Cargo-equivalence table with explicit
differences and missing features". This is both, kept current with
andlang-build main. `andlang` is the installed dispatcher
(`dispatcher.md`), which sends each command to the compiler or to
andlang-build.

Status is one of:

- **done**: implemented and checked by the named suite;
- **partial**: what is missing is said;
- **not yet**: planned in #19, #20, #22 or #23;
- **by design**: deliberately different from Cargo, with the reason.

Suites are `scripts/NAME.sh` or a CI workflow, and "cli N" means section
N of `tests/cli`. `conformance` is the table-driven records of
`tests/conformance` (`conformance.md`), run against the installed
`andlang` with a store and HOME of their own.

`scripts/conformance.sh` checks this table before it runs the records.
Every row must have a known status, a row that is done or partial must
name where it is tested, every suite and section it names must exist, and
every command the records run must be cited by a row that names it.

## Projects

| Cargo | Andlang | Status | Tested | Difference |
|---|---|---|---|---|
| `cargo new`, `cargo new --lib`, `--name` | `andlang new DIR [--lib] [--name NAME]` | done | cli 6; conformance | Refuses an existing directory and invalid names, creating nothing |
| `cargo init` | `andlang init [DIR] [--lib]` | done | cli 6; conformance | Keeps an existing `src/main.and`; refuses a directory with a manifest |
| `cargo add --path` | `andlang add --path DIR [--rename ALIAS] [-p NAME]` | done | cli 8; conformance | Writes one line, keeps comments and spacing, rolls back a cycle |
| `cargo add NAME`, `--git` | none | not yet | | No registry or Git dependencies yet (#19 C) |
| `cargo remove` | `andlang remove ALIAS` | done | cli 8; conformance | Restores the manifest exactly as it was written |
| Workspaces: members, globs, `exclude`, `default-members`, root package | `[workspace]` in `andlang.toml` | done | cli 4; compare 1, 3 | Only a trailing `/*` glob. A package below a workspace that does not list it is an error, not silently separate. The members are the ones listed, where Cargo also makes every path dependency inside the workspace's directory a member (`workspaces.md`) |
| `-p`, `--workspace`, nearest package | `andlang build -p NAME`, `--workspace`, and the same for the other commands | done | cli 4; conformance; compare 1 | A name that is no member, or an excluded one, is an error that builds nothing |
| Workspace inheritance (`workspace.package`, `workspace.dependencies`) | none | not yet | | Each member states its own version and dependencies. The compiler reads each member's manifest itself and stops at `version.workspace = true` (E0203), and andlang-build rejects `[workspace.package]`. Revisit in v0.3 with D022: `version.workspace = true` changes package identity, so root selection, effective member manifests, lock identity and identical results from the compiler and the driver come first ([#19](https://github.com/acoliver/andlang/issues/19#issuecomment-7703996509)) |

## Building and running

| Cargo | Andlang | Status | Tested | Difference |
|---|---|---|---|---|
| `cargo build` | `andlang build` | done | cli 2, 4; first-result; incremental; conformance | Every action is cached in one store per user, shared by all checkouts (`store.md`) |
| `cargo build --release` | `andlang build --release` | done | cli 6, 11; variants; conformance | Builds the release profile only |
| `--profile NAME`, custom profiles | none | not yet | | Debug and release only, with `--release` and `--contracts` meanwhile. Planned after Gate 3: one driver-owned `[profile]` table with inline values, read alike by the compiler and the driver, validated by the driver, with the resolved settings in action keys ([#19](https://github.com/acoliver/andlang/issues/19#issuecomment-7703996509)) |
| Contract levels | `--contracts=all\|safety\|none` | done | variants | Andlang only |
| `cargo check` | `andlang check` | done | cli 11; conformance; compare 4 | No C compilation or link. The store keeps warnings and shows them again. |
| `cargo check --tests`, `--all-targets`, `--example NAME`, `--examples` | `andlang check` with the same flags | done | cli 11; compare 4 | Test checks emit temporary C units but compile and run nothing. Examples and benchmarks use their own `main`. See [targets](targets.md) for selection and the files written. |
| `cargo run -- ARGS` | `andlang run -- ARGS` | done | cli 1, 2; conformance; compare 4 | Exit status and signals pass through; a program macOS kills at exec is run again once (`notes/macos-exec-kills.md`) |
| `--bin`, `--example`, `examples/` | `andlang build --example NAME`, `andlang build --examples`, `andlang run --example NAME` | partial | cli 21, 21b; conformance | `examples/NAME.and` or `examples/NAME/main.and` with its modules, built as programs of their own that import the library (`targets.md`). One `src/main.and` per package, so no `--bin` |
| `--target`, `runner` | none | by design for now | variants 9 | Builds for the host only. `--target` is refused as an unknown option |
| `-j N`, `--jobs N` | the same, or `ANDLANG_JOBS`, or a parent's jobserver | done | cli 10, 14, 15 | `-j` wins over `ANDLANG_JOBS`, and is the limit across every build sharing the store, not only this one. A parent `make` or Cargo's tokens are shared. A value that is not a positive number is a usage error |
| `--locked`, `--frozen` | the same, on `andlang.lock` | done | cli 5; cargo 11i | The lock records the package graph, without digests. Source edits do not change it. `--frozen` is `--locked` and `--offline`, as in Cargo |
| `--offline` | `--offline`, or `CARGO_NET_OFFLINE` | done | cargo 11i | Path dependencies need no network. Cargo providers named from crates.io are resolved and built with Cargo's own `--offline` from what Cargo's home holds |
| `--timings` | `--timings`, and `target/andl/*/build.json` | done | cli 7 | Per action: wait, run, CPU, peak memory, outcome |
| Why something rebuilt | `andlang explain [--release] [--tests] [--against V]` | done | cli 2; variants | Names the input that changed for each rebuilt action |
| `--message-format=json` | `--error-format=json` | done | cli 11 | The compiler's JSON diagnostics, one object per line, passed through unchanged; the tool's own progress stays text, as Cargo's does. `--error-format=short` is the default. The compiler has not ported `human`, which is refused |
| `cargo clean`, `clean --release` | `andlang clean`, `clean --release` | done | cli 6; conformance | Removes the worktree's views only, also where `target` is a link. The shared store and other checkouts stay usable |
| Shared cache across projects (sccache) | built in | done | worktrees; first-result | |
| `CARGO_TARGET_DIR` | `--cache-dir`, `ANDLANG_CACHE_DIR`, the user setting | done | cli 2 | Selects the store. Views always go under `target/andl` |
| `build.rs`, code generation | `andlang generate DIR`, `generate.toml`, `provider = "generate"` | partial | cli 12, 26; generated | Declared tools, inputs and outputs only. `build`, `check`, `test` and `andlang action` run the root package's generators. Not yet: native outputs, an Andlang program as the tool, another target (`generated.md`) |
| `cargo build` of Rust dependencies | `provider = "cargo"` dependencies | done | cargo | Static libraries through `extern "C"`, host target only (`cargo.md`) |
| Split debug info (`split-debuginfo`) | `--dsym` on macOS | done | cli 9 | |
| A program a tool may edit in place | `--writable` | done | cli 9b | Cargo's `target/` holds copies; Andlang's views are links to the store unless asked |

## Testing and documentation

| Cargo | Andlang | Status | Tested | Difference |
|---|---|---|---|---|
| `cargo test`, `cargo test FILTER` | `andlang test [-- FILTER]` | done | cli 2, 4; conformance; compare 4 | `@test` functions in the entry module. The filter follows `--`, as the positional argument is a package directory. A filter that matches nothing is an error, where Cargo runs no test and succeeds |
| Integration tests in `tests/` | `andlang test`, `test --test NAME` | done | cli 21; compare 4 | Each `tests/NAME.and` is a test program importing the library, run after the package's own tests; failures name the file. Cargo accepts several `--test NAME` options, Andlang only one (`targets.md`) |
| Doc tests | `andlang test`, `test --doc` | done | cli 22; compare 4 | Code blocks in `///` and `//!` comments of a library, with `no_run`, `should_panic`, `compile_fail` with required error codes, `ignore` and hidden lines; failures at their line and column (`doctests.md`) |
| `cargo test --no-run` | `andlang test --no-run` | done | cli 15; conformance | Prints the test program's path in the worktree, one line, rather than Cargo's `Executable` line on stderr |
| `[dev-dependencies]` | none | not yet | | The compiler's manifest has no such table |
| `cargo bench` | `andlang bench`, `--bench NAME`, `--runs N` | partial | cli 23; conformance | Programs in `benches/`, as Cargo with `harness = false`: built in release mode, timed over N runs with min, median, max and the load average (`bench.md`). No benchmark attribute in the language |
| `cargo doc` | `andlang doc` | done | cli 22b | One HTML page per library: public items with their signatures as written, doc comments as Markdown, fields, variants and methods (`docs.md`). No links between items yet |

## Dependencies and the graph

| Cargo | Andlang | Status | Tested | Difference |
|---|---|---|---|---|
| Path dependencies, renamed dependencies | `ALIAS = { path = "..." }`: the key is the name it is imported by | done | cli 4 | Cargo renames with `package = "..."`; here any key may name any package |
| Git dependencies | none | not yet | | Waits on the compiler reading them (#19 C) |
| Registry dependencies, version ranges | none | by design for now | | Deferred until needed (#19 C); the eventual work and the solvers to evaluate are recorded in `registry.md` |
| Features | none | by design | | §9.5 restricts native features. Cargo features belong to Cargo providers |
| `[patch]`, `[replace]` | none | not yet | | With path dependencies only, a dependency is changed by editing its path. Needed once Git or registry dependencies exist (#19 C) |
| `cargo tree`, `-i`, `-d` | `andlang tree [-i NAME] [-d]` | done | cli 4; conformance; compare 2, 3 | Packages are named by directory, so two packages with one name are told apart, where Cargo allows one package of a name and version in a graph. A cycle is reported as the path that closes it, each package by name and directory |
| Why a package is in the graph | `andlang why NAME` | done | cli 4; conformance | Lists every path from each member to it. A workspace member outside the selection, and a name in no graph, are told apart. Cargo has no direct equivalent; `cargo tree -i` is the closest |
| `cargo metadata` | `andlang metadata` | done | cli 4; conformance; compare 1, 2 | JSON, version 1 |
| `cargo fetch`, `update`, `vendor` | none | not yet | | No remote dependencies to fetch yet |
| `cargo package`, `package --list`, `--no-verify` | `andlang package`, `package inspect`, `package verify` | done | cli 18 | A reproducible ustar archive of the manifest (normalized), sources and notices only; a license file is required unless `--no-license`; path dependencies are refused (`package.md`) |
| A library for Rust consumers (cdylib/staticlib crates) | `andlang package --for cargo` | partial | cargo 15, 15b to 15g | A Cargo source crate around a library, its Andlang dependencies and the crates.io crates they call, with exports of scalars, `char` by value, `@repr(C)` structs, `extern "C" fn` pointers and raw pointers (pointer-and-length pairs as slices): façade, build shim, interface, verification by `cargo package`, `cargo test` and `cargo doc`; used through a path, Git and an isolated test registry; local Cargo packages refused (`cargo-export.md`) |
| Editing a library a Rust program uses, without rebuilding the program | `andlang cargo run`/`test` with `-p NAME` and `--lib`, `cargo andlang run`/`test` | done | cargo 16, cli 16; workloads; windows | The library as a shared provider chosen at launch through a per-run manifest checked against the interface and the provider's SHA-256; a body edit starts no Cargo or rustc, debug or release. The Windows workflow exercises `cargo run` with GNU and MSVC (`cargo-andlang.md`) |
| `cargo publish` | none | not yet | | No registry yet (#19 C). Publishing to Cargo is #22 |

## Tools and installation

| Cargo | Andlang | Status | Tested | Difference |
|---|---|---|---|---|
| Installing the toolchain (rustup) | `scripts/install.sh PREFIX` | done | cli (every run installs into a fresh prefix) | Built from the C seed with only a C compiler |
| `cargo install --path`, `uninstall`, `install --list`, `--root`, `--force`, `--debug` | `andlang install`, `andlang uninstall` | done | cli 16; conformance | Root from `--root`, `ANDLANG_INSTALL_ROOT`, then `~/.andlang`. A file andlang did not write, or that changed since, is not replaced without `--force` and never removed by uninstall (`install.md`). Installing from Git or a registry waits on those dependencies |
| External subcommands `cargo-NAME` | `andlang-NAME` | done | cli 3 | Only from the installation's `lib/andlang`, never from `PATH` or the working directory; built-ins cannot be shadowed (`dispatcher.md`) |
| `cargo --version` | `andlang --version` | done | cli 2, 17 | Names the compiler and build tool, and the tool protocol. A tool from another installation refuses to run, naming both protocols (`dispatcher.md`) |
| `cargo fmt`, `--check`, `-p`, `--all` | `andlang fmt [--check]`, with files or for the selected packages | done | cli 1, 19, 21 | The compiler's own formatter, over `src/` and every example, integration test and benchmark |
| Complexity budgets (clippy's `cognitive_complexity`, `too_many_arguments`, `too_many_lines`) | `andlang metrics` | done | cli 19 | Five metrics per function from the compiler's own parse, budgets in `andlang-lint.toml` with explained suppressions, `--json` and `--against` (`lint.md`) |
| `cargo clippy`, `--fix`, `--message-format=json` | `andlang lint`, `--changed`, `--fix`, `--json`, `--sarif` | partial | cli 20; windows | Three shipped ast-grep rules and the repository's YAML rules check changed sources. The semantic rule `andlang.unit-binding` checks whole programs even with `--changed` (`lint.md`). |
| Cache status and cleanup (`cargo cache`, `cargo-sweep`) | `andlang cache status\|gc\|verify`, `ledger` | done | faults; diskfull; cli 2 | Size cap, free-space reserve, verification |
| Windows | `andlang` built with MinGW-w64 GCC | partial | windows | Native builds without Rust tools, including a workspace with a Rust member. Cargo providers with GNU Rust, exports and managed edits, including a virtual workspace. The workflow runs `tests/faults`, `tests/incremental`, `tests/variants` and selected Cargo cases (`reference-machines.md`) |

## Missing features

The rows above that are not done, by what they wait on:

- **On the compiler:** `[dev-dependencies]`, human-readable
  diagnostics, further semantic lint rules, a benchmark attribute, more than one program per
  package (`--bin`), and `@repr(C)` enums for the Cargo export (E0200).
- **On both:** workspace inheritance, in v0.3 with D022, and custom
  profiles, after Gate 3. The compiler's manifest reader and
  andlang-build's would each have to accept them alike.
- **On remote dependencies (#19 C):** Git and registry dependencies,
  `cargo add NAME`, `fetch`, `update`, `vendor`, `[patch]` and `publish`.
- **On this repository:** on Windows, the parts of
  `tests/cargo` with no PowerShell step yet; and an exported crate statically linked into an MSVC
  Rust program, which is refused, while managed mode works
  (`cargo-export.md`). It needs the compiler to make MSVC archives
  (acoliver/andlang#232).
- **By design, for now:** one target, the host. Features belong to Cargo
  providers, since §9.5 restricts native features.
