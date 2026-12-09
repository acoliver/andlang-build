# Rust dependencies built by Cargo

Status: first version, for acoliver/andlang#21. One local Cargo package per
program, on the host target. The code is `pkgs/build/src/cargo.and`, and
`tests/cargo` checks everything this page claims.

## What a package writes

```toml
[dependencies]
glue = { provider = "cargo", path = "rust/glue" }
```

`rust/glue` is an ordinary Cargo package with a `Cargo.lock`. The program
links the static library Cargo builds from it. Andlang code calls it through
`extern "C"` declarations, and the Rust side exports `#[no_mangle] extern "C"`
functions. D025's projected declarations, which would make
`import glue.{...}` work, do not exist yet.

Both compilers accept the entry and leave it to the build tool
(acoliver/andlang#34, merged).
The keys may be in any order. An entry the compiler rejects, such as a
`version` beside a `path`, fails the build before any Rust tool starts.
`features = [...]` is passed to Cargo. `tree` lists the package marked
`[cargo]`, and `metadata` lists it under `providers`.

## The cargo action

The build gains one action, between `emit-c` and the C compiles:

```
emit-c -> cargo -> cc-compile (each unit) -> link
```

`cargo` runs `cargo rustc --lib --locked --crate-type staticlib` in the
package directory. Its outputs are the archive and the list of native
libraries rustc says a link with it needs. The link takes the archive after
the program's objects, then those libraries.

It comes after `emit-c` so that an error in the Andlang code is reported
before a Rust build starts.

## What the action is keyed on

Like the other actions, the key holds what the tool reads and no paths.

| Input | How it enters the key |
|---|---|
| The Rust toolchain | What `cargo -vV` and `rustc -vV` report |
| Profile | Debug or release, and the Cargo features |
| The package | Every file in its directory, by content, except `target` and `.git`. This includes `Cargo.lock`, which pins registry crates by checksum |
| Cargo settings | Config files in the directories above the package and in Cargo's home |
| A workspace above | Any `Cargo.toml` in the directories above, since Cargo looks upward for a workspace |

Cargo runs with a cleared environment. Only `PATH`, the tools' home
directories, `RUSTUP_TOOLCHAIN`, proxy and certificate settings and `TMPDIR`
pass through, plus `CARGO_INCREMENTAL=0`. So `RUSTFLAGS` or a `CARGO_*`
variable in the caller's shell cannot change the result.

rustc is told to record the package directory as `.`. Two checkouts of the
same source then produce byte-identical archives and share one stored
result. `tests/cargo` builds the same package from two directories and into
two stores, and compares the bytes.

## Identifying the tools on a cache hit

A stored result is used without running Cargo or rustc at all. That needs
the toolchain's identity without asking the toolchain, so the answer is
remembered in the store, as the compiler's digest already is.

- **What names the memory:** the package directory, the `cargo` and `rustc`
  found on `PATH`, rustup's settings file, `RUSTUP_TOOLCHAIN`, and any
  `rust-toolchain` file at or above the package. These decide which
  toolchain rustup selects.
- **What validates it:** the size, inode and modification time of the real
  `rustc` and `cargo` binaries in the selected toolchain.
- **When the tools are asked again:** whenever Cargo is about to run. If
  the answer differs from the remembered one, the key is recomputed first.

rustup can select a toolchain per directory, so the first build in a new
checkout asks once (three short commands) and builds nothing.

`tests/cargo` puts logging wrappers for `cargo` and `rustc` first on `PATH`
and asserts the log is empty after a no-change build and after a private
Andlang edit.

## Reuse after reviewing host code

For a fixed provider, a developer or CI owner can approve reuse across
Andlang edits and checkouts. This requires reviewing the build scripts,
proc macros and their transitive dependencies. Leave approval unset for
code whose inputs you cannot account for. The default policy below then
delegates freshness to Cargo.

For example, suppose a generator reads `../value.txt` relative to the
Rust package. From the Andlang application, run

```sh
export ANDLANG_CARGO_INPUTS=../value.txt
ANDLANG_CARGO_REVIEW=show andlang build
```

The driver prints the review digest and stops with a usage error before
invoking Cargo. Leave the inputs variable unset for a self-contained
provider such as the serde fixture. For multiple files, separate their
relative names with newlines. Review the code, pin the printed digest
outside the checkout, and supply it to subsequent builds.

```sh
export ANDLANG_CARGO_REVIEW='<reviewed digest>'
andlang build
```

Keep the approval fixed in CI. Automatically approving whatever digest a
checkout prints would give new host code the same authority. The digest
covers package contents including Cargo.lock, the tracked Cargo settings
and ancestor manifests, profile, requested features and declared input
names. A mismatch reports the new digest and uses ordinary policy.
The archive key also covers the Rust toolchain identity, the contents of
the declared files and hashes of the environment passed to Cargo. A data
edit therefore causes a miss under the same review. An Andlang-only edit
can reuse the archive and native link arguments with zero Rust processes
once that checkout's toolchain is known.

### What the reviewer promises

The digest identifies a decision. The reviewer must establish that the
locked graph produces interchangeable results across directories given
these inputs. This includes generated code, link arguments, and all host
code run by Cargo. Treat extra files as data. Include executable inputs
in the reviewed package. Assume immutable registry sources, trusted
tools and stable platform libraries. Revoke approval when those assumptions
change. Keep host code that reads undeclared files, time, network,
machine state, mutable external tools or path-dependent configuration
on ordinary policy. The driver has no sandbox or complete read trace.
Cargo's own fallback also relies on correct dependency declarations.

On a reviewed miss the driver starts with an empty Cargo target. This
costs a full Rust build but prevents an old generated file from surviving
a declared input change that Cargo missed. The store retains the archive
and link metadata, then discards the temporary target. Concurrent callers
share the existing per-key producer lock. A waiting caller checks inputs
again before accepting the result.

The driver rejects missing declared files, directory links, dangling
links and dep-info paths outside the package, named inputs and fresh
target. It checks package and declared inputs again before publication.
Changes reverted between samples can escape detection. Literal package
or temporary paths in the archive prevent publication. Matching native
link arguments fail the reviewed build. Encoded paths, parent directories
and unreported reads still require review. A detected path in a reviewed
archive can therefore cost a fresh Cargo build each time. Remove approval
to recover ordinary incremental Cargo behavior.

See the [measurements](../results/cargo-review.md) for costs and coverage.

## Ordinary fallback

A key can only cover what the tool can see. Where it cannot see, the result
is not stored, and Cargo runs on every build. Cargo's own freshness rules
then decide what it redoes, as in a plain `cargo build`. The build reports the scripts and macros Cargo identified. If either is
present, the driver skips the extra archive read and checkout-path scan.
It still hashes the archive for linking. For a graph without host code,
the path scan remains necessary before sharing a result.

| Case | Why |
|---|---|
| A build script anywhere in the Cargo graph | It is host code that can read any file or variable |
| A proc macro anywhere in the graph | The same |
| A library that contains its own package directory, as `env!("CARGO_MANIFEST_DIR")` puts it there | Another checkout would be handed this one's path |

The driver compares tracked package files before and after Cargo runs,
even on this fallback path. A difference stops the build before linking.
This comparison cannot detect a change that is reverted between samples.
Files outside the package still depend on Cargo learning about them.
The proc macro fixture reads an external number and emits an
`include_str!` for the same file so rustc records the dependency. The
test changes only that number and compares the result with a clean build.
A macro that reads an undeclared file can fool Cargo itself.

When Cargo finds nothing to do, the archive it reports is the same bytes as
before, so the link is still reused.

This is the common case for real crates. A package that uses `serde` with
`derive` has four build scripts and one proc macro in its graph. On this
Mac its first build took 3.8 s in Cargo, and each later build took about
0.15 s for Cargo to confirm nothing changed.

## What fails the build

For a result that will be stored, anything the key does not cover is an
error, not a guess:

- **A file outside the key.** Cargo's dep-info lists every local file rustc
  read. One outside the package directory, or under its `target` or `.git`,
  fails the build and names the file. That covers a path dependency, an
  `include_str!` and a `[patch]` pointing elsewhere.
- **A workspace above.** A package that belongs to a Cargo workspace in a
  directory above it is refused, because that workspace's manifest and lock
  decide the build.
- **A change during the build.** The package's files are hashed again after
  Cargo exits. A difference fails the build, since the library may match
  neither version.
- **No `Cargo.lock`.** Refused, with the command that makes one.
- **Two Rust providers in one program.** Each Rust static library carries
  its own copy of Rust's standard library, and two collide at link time.
  They must be one Cargo package.
- **A registry package named directly** (`package = "memchr"`). Not built
  yet; see below.

`tests/cargo` has a check for each. `tests/cargo/controls.sh` removes seven
of the safeguards from the source one at a time and reruns the checks; each
removal makes at least one check fail.

## Cargo's working files

Under ordinary policy Cargo's target directory is a scratch area of the store,
`scratch/cargo-<toolchain>/target`.

- **Shared:** every checkout uses the same one, so a registry crate is
  compiled once for all of them. Cargo's own fingerprints keep checkouts
  apart.
- **One Cargo at a time:** a build takes the area's lock before it takes any
  job slot, so a build waiting for the area holds no slot.
- **Job slots:** Cargo gets `-j N`, where N is the number of slots this
  build could take at that moment. Under a parent's jobserver N is 1.
- **Counted and collected:** `cache status` reports scratch bytes. They
  count toward the store's limit, and collection removes scratch areas
  before it evicts any result, since Cargo can make them again. An area in
  use is left alone.

## Measured costs

Single runs on a loaded M4 Max, so these show scale, not precise timings.

| What | Size or time |
|---|---|
| One Rust static library in the store | 18.7 to 19.1 MB, debug or release, because it includes Rust's standard library |
| Hashing and storing that archive | about 0.1 s |
| The test fixture's program (calls `memchr`), debug | 1.5 MB |
| The same program, release | 40 KB |
| Scratch after one debug build of a package with no dependencies | 38 MB |
| Scratch after debug builds of two small packages, one using `serde` with `derive` | 90 MB |

The archive size matters for the store's limit. Each distinct version of the
Rust source stores a new 19 MB library, against about 0.5 MB for a distinct
Andlang change. The default 10 GiB cap holds roughly 500 of them.

## Limits of this version

- **`extern "C"` only.** No Rust API is projected into Andlang, so the
  boundary is hand-written on both sides.
- **Local packages only.** `package = "name", version = "..."` needs a
  generated Cargo package and lock, which is not built.
- **One provider per program.** Several need to be built together as one
  Cargo graph so they share one copy of Rust's standard library.
- **Host target only.**
- **Tools named in Cargo config.** A `build.rustc`, wrapper or linker set in
  a config file is covered by the config's text, not by that tool's
  contents.
- **No jobserver offered to Cargo.** Cargo is given `-j`, not a shared pool,
  so rustc's own threads are not counted against the slots.
- **Rust warnings are not shown** on a successful build.
- **Cargo's registry and git caches** in Cargo's home are outside the
  store's accounting.
- **`andlang.lock` does not record providers.** The Cargo package's own
  `Cargo.lock` pins its crates, and `--locked` is always passed to Cargo.
- **`tree -i` and `why` do not answer for Cargo packages.**
