# The managed edit loop: `andlang cargo` and `cargo andlang`

Status: built (`andlang cargo`, `cmd/cargo-andlang`,
`pkgs/build/src/managed.and`, checked by `tests/cargo` section 16), for
acoliver/andlang#22 ("Managed development") and D025 §6.B. It builds on
the exported crate (`cargo-export.md`), which is the static mode.

## What it is for

With the exported crate, a Rust program links the Andlang library
statically. An edit to the Andlang code reruns the crate's build script,
rebuilds the archive, and makes rustc relink every program that uses it.
The managed mode keeps the same crate and the same Rust API, and moves the
Andlang code into a shared library chosen when the program starts. An edit
to a function body then costs one Andlang build and no Rust tool at all.

#22 sets the bar: for a private provider edit, zero rustc, zero façade or
downstream recompilation, and the new behavior through the existing Rust
program; a consumer-only edit leaves the native code alone; an interface
change rebuilds what depends on it or says why it cannot.

## Commands

```
andlang cargo run [--bin NAME] [-p NAME]... [--release] [--cargo] [-- ARGS]
andlang cargo test [-p NAME]... [--lib] [--release] [--cargo] [-- ARGS]
cargo andlang run ...        # the same driver, through `cargo-andlang`
```

`-p NAME` selects a package of a Cargo workspace, and may be repeated;
`--lib` tests only the libraries. Both are passed to Cargo, and each
selection keeps its own record of what Cargo last built, so switching
between selections never launches another selection's executables. In a
large workspace they keep a test run from building every package's tests:
`tests/workloads` runs three packages of real-disunity's 33.

`cargo-andlang` is a small installed program, `PREFIX/bin/cargo-andlang`,
that Cargo finds on `PATH` for `cargo andlang`. It runs `andlang cargo`
with the same arguments, finding `andlang` the way a crate's build script
does (`ANDLANG`, or `PATH`), so the work is done once, in `andlang-build`. Run from the Rust program's
directory, which holds `andlang-managed.toml`:

```toml
# The Andlang libraries this program uses in managed mode.
libraries = ["../geom"]
```

Each entry is an Andlang library package. The program depends on its
exported crate as `package --for cargo` lays it out, at
`LIB/target/andl/package/cargo/NAME-VERSION`, by path. Nothing in the Rust
program changes between the static and managed modes; plain `cargo run`
still builds it statically.

## One façade, two modes

The crate's `src/lib.rs` keeps every public function as it is. Only the
private `sys` module, which the public functions call, has two forms:

- `#[cfg(not(andlang_managed))]`: the `extern "C"` block, linked to the
  static archive. This is the existing crate.
- `#[cfg(andlang_managed)]`: functions with the same signatures that call
  through a table of function pointers, loaded once from the shared
  library the launch manifest names.

The build script already runs `andlang cargo-shim`. When `ANDLANG_MANAGED=1`,
which only the driver sets, the shim builds nothing. It turns on
`andlang_managed`, writes no digest into the crate, and asks Cargo to rerun
it only when `andlang-interface.json` or `ANDLANG_MANAGED` changes. So no
body digest, provider path or revision ever reaches Rust source or a Rust
artifact (D025). Switching modes reruns the build script and rebuilds the
crate once.

`src/lib.rs` also holds the interface ID, the SHA-256 of
`andlang-interface.json`. The interface file describes the exports, their
types, the mirrored structs and the compiler revision, and not the bodies,
so a body edit leaves both files byte for byte the same.

## One run of the driver

1. **Regenerate each crate** from its Andlang package, as `package --for
   cargo` does but without verification, writing only the files whose bytes
   changed and removing the ones no longer generated. An unchanged file keeps
   its bytes and modification time.
2. **Build each provider**, the library as a shared library (`build
   --lib=shared`) from the crate's `andlang/` and `andlang-deps/`. It is an
   action of the shared store, keyed like the shim's archive plus "shared",
   so a rollback or another worktree with the same sources is a hit. The
   result is hard-linked to
   `target/andl/managed/providers/andlang_NAME-DIGEST.dylib` (`.so` on
   Linux), whose name holds the first 16 characters of its SHA-256. No
   provider file is ever written twice or changed in place.
3. **Decide whether Cargo has anything to do.** The driver hashes everything
   Cargo reads that it can name:
   - the workspace's `Cargo.toml` and `Cargo.lock`, even when the root
     has no package of its own;
   - every file of each local Cargo package, except `target/` and `.git/`.
     For a link to a file the digest includes the resolved path and bytes;
   - the Rust side of each managed crate (`Cargo.toml`, `build.rs`,
     `src/lib.rs`, `andlang-interface.json`), and not its Andlang sources;
   - `.cargo/config*` and `rust-toolchain*` in the program's directory and
     above;
   - the `CARGO*` and `RUST*` variables and `PATH`, except rustup's
     bookkeeping (`RUST_RECURSION_COUNT`, `RUSTUP_TOOLCHAIN_SOURCE`).

   If that digest equals the one recorded after the last successful Cargo
   build, and its executables are still the files Cargo made then (same
   modification time, size and inode), Cargo is not started. The second
   condition matters: plain `cargo run` replaces the same file with a
   static build, which must not be launched as the managed one.
   Otherwise the driver runs `cargo build` (or `cargo test --no-run`) with
   `ANDLANG_MANAGED=1` and `--message-format=json-render-diagnostics`,
   takes the executables from Cargo's messages, and learns the local
   packages from `cargo metadata --offline`. The digest it records is taken
   before Cargo runs, so an edit made during the build is seen next time.
   On the very first run the driver asks `cargo metadata` for the local
   packages before taking the digest, so the second run can already skip
   Cargo. Older records without the workspace root require a new metadata
   query. If metadata is unavailable, a package tree cannot be read, or
   it contains a directory link, the driver leaves the freshness decision
   to Cargo. It never descends into directory links, which can loop.
   `--cargo` runs Cargo regardless.
4. **Publish.** The driver first makes a private hard link in `runs/` for
   each provider. After that succeeds, `target/andl/managed/current.launch`
   is replaced in one rename. A failed build publishes nothing and launches
   nothing; there is no falling back to the last good build.
5. **Launch.** Each run gets its own manifest,
   `target/andl/managed/runs/PID-N.launch`, named to the program by
   `ANDLANG_LAUNCH_MANIFEST`, and removed when the program exits. Two
   programs started a moment apart therefore keep the builds they were
   given, even if a publication happens between their launch and their
   first call. For `test`, each test executable is run in turn with its
   own manifest. These manifests name the private links, while
   `current.launch` names the published files in `providers/`. The driver
   removes the links after the last executable exits or on error.

## Several libraries

A program may name several libraries. Each is its own provider, with its
own copy of the Andlang runtime, and one launch manifest selects them all.
A provider's only visible symbols are its `@export` functions, on macOS
(`nm -gU`) and on Linux (`nm -D --defined-only`). The runtime inside one
copy cannot bind to another's, and no copy is shared. The libraries
therefore share no state: memory one allocates is freed by the same one,
which the exported API, passing only scalars, structs and pointers the
caller owns, already requires.

A library's Andlang dependencies are inside its provider, so an edit two
dependencies down rebuilds that one provider. Another program that names
the same library, with the same sources and toolchain, gets the provider
from the shared store.

## The launch manifest

```
andlang-launch 1
library geom 3f2a...(interface ID) 9c41...(provider SHA-256) /abs/path/andlang_geom-9c41....dylib
```

## The loader

On the first call into a managed library, the façade:

1. reads the manifest that `ANDLANG_LAUNCH_MANIFEST` names, and refuses
   it unless its first line is `andlang-launch 1`;
2. finds its library's line, and refuses it unless its interface ID is
   the one compiled into the crate;
3. reads the provider file and refuses it unless its SHA-256 is the one in
   the manifest. This happens before `dlopen`, so the library's
   initializers run only for the exact bytes the driver built;
4. opens it with `dlopen(RTLD_NOW | RTLD_LOCAL)`, or on Windows with
   `LoadLibraryW`, resolves every export with `dlsym` or `GetProcAddress`,
   and refuses the library if one is missing;
5. keeps the table until the process exits. It never unloads or replaces
   it.

Each refusal panics with a message saying what did not match and what to
run. A program built in managed mode and started without the driver stops
the same way. Nothing searches a path or falls back.

The checks bind the program, the manifest and the bytes together. They are
not a sandbox: whoever can write the store or the program's `target/` can
already change what runs.

## What is tested

`tests/cargo` section 16 (+16) uses `tests/cargo/export-structs/geom` and a
Rust program that calls it. `cargo` and `rustc` are wrappers that log each
start.

- The first `andlang cargo run` builds the provider and the program,
  publishes the manifest and shows the library's answer.
- With nothing changed, the provider is a store hit and neither Cargo nor
  rustc starts.
- **A body edit** shows the new answer with neither Cargo nor rustc
  started, and the crate's Rust files keep their bytes and modification
  times.
- **A stale provider as a negative control:** the same program, started with
  the manifest saved before the edit, gives the old answer, so the probe
  tells the builds apart.
- **Rollback:** undoing the edit and redoing it takes each provider from the
  store, with no Rust tool.
- **Delayed first call:** nine body edits each produce a new answer without
  running Cargo or rustc. The original provider name has been pruned when
  the waiting program makes its first call and gets the original answer.
  The run directory is empty after exit.
- **Stale and wrong manifests:** a provider whose bytes do not match,
  another interface, another protocol and no manifest each stop the
  program with their own message.
- **Interrupted publication:** the driver is killed at six points spread
  across a run after an edit. After each kill, `current.launch` is whole
  and names a provider whose bytes match its digest, and the next run
  shows the last edit.
- **A consumer-only edit** rebuilds the program alone; the provider is a
  hit.
- **An interface change** (a new export the program does not use)
  regenerates the façade, and Cargo rebuilds it and the program.
- `andlang cargo test` runs the program's tests against the current
  provider: after a body edit they see the new answer with no Rust tool,
  and the old expectation fails.
- **Both modes:** plain `cargo run` builds the same program statically and
  follows an edit once the crate is made again. After that, the managed
  run rebuilds the program, not launching the static one.
- `cargo andlang run` is the same loop, and a body edit through it starts
  no Cargo build.
- `--release` runs the release program with a release provider; a body
  edit reaches it with no Cargo, and the debug program stays the debug
  one.

Section 16b (+5):

- one program uses three managed libraries (`geom`, `bytes`, and `geo`,
  which has Andlang dependencies two deep), and one manifest selects all
  three;
- an edit to `geo`'s dependency's dependency rebuilds `geo`'s provider
  alone, with no Cargo or rustc, and the others are hits;
- a second program that uses `geo` gets its provider from the shared
  store.
- an interface change the program cannot use (`six` takes a second
  parameter) is diagnosed by rustc at the call (`E0061`), and nothing is
  published or launched; undoing it runs again with the provider from the
  store.

The CLI suite checks that an installation has `cargo-andlang` and that it
reaches the managed loop.

Three negative controls each fail the check aimed at them, and nothing
else:

- the loader without its digest check: the mismatched provider is loaded;
- each program given `current.launch` rather than its own manifest: the
  held program gets the newer provider;
- the driver checking only that its executables exist: it launches the
  static program plain Cargo left (`Area 1006` for `Area 1106`).

## Measurements

`scripts/managed-measure.sh MODULES FUNCTIONS EDITS PROFILE` generates a
Rust program of MODULES modules of FUNCTIONS functions, all reachable from
`main`, that calls `geom`. It times the cold builds, then each body edit
through both paths, and reports disk. The static path is `andlang package
--for cargo --no-verify`, then `cargo run`, with incremental compilation
on. It is not run in CI.

On the Mac (M-series, 16 cores), with other work running:

| Program | Profile | Load | Static edit | Managed edit |
|---|---|---|---|---|
| 100 × 50, 35,406 lines | debug | 7 to 10 | 6.2 to 12.3 s | 0.50 to 0.75 s |
| 50 × 50, 17,706 lines | release | 15 to 20 | 2.3 to 2.6 s (the first, 7.7 s) | 0.48 to 0.76 s |
| the section 16 program | debug | 7 to 9 | 0.95 to 1.0 s | 0.46 to 0.48 s |

In a Linux container on the same machine, 20 × 20 in debug: static 0.87 s,
managed 0.23 s.

Every managed edit started no Cargo, and every program printed the edited
answer. The static edit grows with the Rust program, because the crate's
identity changes and Cargo rebuilds the program that depends on it. The
managed edit does not, since it builds only the Andlang library: the
shared-library build is about 184 ms of it. The rest is the driver
identifying the toolchain, reading the exports, hashing what Cargo reads
and launching. None of it is tuned.

Disk, after the 100 × 50 debug run: static `target/` 2.2 GiB, managed
`target/` 1.7 GiB, of which the providers kept are 240 KiB, and the shared
store 444 KiB. The cold builds took 195 s static and 131 s managed. Both
build the same Rust program, and the host's load moved during them, so
the difference says little.

## On Windows

Managed mode works on Windows x64 with Rust's GNU toolchain, as Cargo
providers do (`cargo.md`). The provider is a DLL. Its name holds the
first 16 hex digits of its digest, as on the other systems, so a new
build never has to replace a DLL a running program has loaded, which
Windows would refuse.

Three changes made it work. Two of them affect every system:

- **The loader** in the generated crate calls `LoadLibraryW` and
  `GetProcAddress` under `cfg(windows)`. Before loading, it turns `/` in
  the path into `\`.
- **The local packages' directories** come from `cargo metadata`, which
  writes `D:\...\Cargo.toml` on Windows. `local_roots` reads `\` there as
  `/`, and refuses a manifest path with no directory. Before this, the
  empty parent was listed as a directory and the run failed with `read
  directory : Invalid argument`.
- **`ANDLANG` for build scripts.** The crates' build scripts run
  `$ANDLANG cargo-shim`, or `andlang` from `PATH`. The driver now sets
  `ANDLANG` to its own path when Cargo runs, as verification already did,
  unless the user has set it. Without that, a driver started by path,
  with no `andlang` on `PATH`, failed on any system.

The `windows` workflow runs the loop with the `geom` fixture:

- the first `andlang cargo run` builds the provider and the program,
  which prints `area 6`;
- a second run has a provider hit, and Cargo is skipped;
- an Andlang edit builds a new DLL, Cargo is skipped, and the program
  prints `area 106`;
- a program waits before loading its DLL while nine edits take the answer
  to `area 206`. After pruning removes the original published name, the
  waiting program makes its first call and prints `area 106`.

The step's own logs had to stay outside the Rust package. Managed mode
hashes every file of a local package, so a log written into it made
Cargo run again. That is the intended behavior.

## Limits of this version

- Switching between `andlang cargo run` and `cargo andlang run` lets Cargo
  check its freshness once, since Cargo and rustup name the toolchain for a
  subcommand (`CARGO`, `RUSTUP_TOOLCHAIN`). Asking rustc which toolchain
  that is would itself start rustc.
- An interface change rebuilds the crate and every program that uses it,
  and a change a program cannot use is diagnosed by rustc. Rebuilding only
  the programs that call the changed function would need Cargo to track a
  finer grain than a crate.
- On Windows, Rust's GNU and MSVC toolchains both work in managed mode
  (`cargo-export.md`, "Rust's MSVC toolchain"). Pruning cannot remove a DLL a
  running program has loaded, so such a file stays until a later run.
- The Cargo digest covers the files of local packages. A build script that
  reads a file outside them is not seen; `--cargo` runs Cargo anyway. A
  toolchain updated in place under the same channel name is not seen either.
  The program is then still correct, but was built by the older compiler.
- The program must depend on the crate at the path `package --for cargo`
  uses. A crate taken from a registry cannot be switched to managed mode
  without a `[patch]`.
- Provider files in `target/andl/managed/providers` are pruned to the
  current selection and the seven newest others. Pruning leaves private
  links alone, including those for libraries not yet loaded. Killing the
  driver can leave links and manifests in `runs/` until manual cleanup
  after the programs have exited.
- Every file of the local packages is hashed on each run. That is cheap for
  a small program. A large workspace would want modification times first.
