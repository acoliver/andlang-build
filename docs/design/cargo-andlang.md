# The managed edit loop: `andlang cargo` and `cargo andlang`

Status: built (`andlang cargo`, `cmd/cargo-andlang`,
`pkgs/build/src/managed.and`, checked by `tests/cargo`; see "What is
tested"), for acoliver/andlang#22 ("Managed development") and D025 §6.B. It
builds on the exported crate (`cargo-export.md`), which is the static mode.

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

There is no `andlang cargo build`. A managed program needs the launch
manifest the driver gives it, so one built and then started by hand would
stop at its first call into a library ("The loader"). `cargo build` builds
the static program, which starts anywhere.

`-p NAME` selects a package of a Cargo workspace, and may be repeated;
`--lib` tests only the libraries. Both are passed to Cargo, and each
selection keeps its own record of what Cargo last built, so switching
between selections never launches another selection's executables. In a
large workspace they keep a test run from building every package's tests:
`tests/workloads` runs three packages of real-disunity's 33.

`cargo-andlang` is a small installed program, `PREFIX/bin/cargo-andlang`,
that Cargo finds on `PATH` for `cargo andlang`. It runs `andlang cargo` with
the same arguments, finding `andlang` the way a crate's build script does
(`ANDLANG`, or `PATH`), so the work is done once, in `andlang-build`. Run
from the Rust program's directory, which holds `andlang-managed.toml`:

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
it only when `andlang-interface.json`, the driver, the `andlang` command
that started it, or one of the variables `ANDLANG_MANAGED`, `ANDLANG` and
`DOCS_RS` changes. So no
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
   changed and removing the ones under `andlang/` and `andlang-deps/` that
   are no longer generated. Other files in the crate directory stay until
   `package --for cargo` replaces it whole. An unchanged file keeps its bytes
   and modification time.
2. **Build each provider**, the library as a shared library (`build
   --lib=shared`) from the crate's `andlang/` and `andlang-deps/`. It is an
   action of the shared store. It uses the same inputs as the static
   archive, with a separate action name and the linker identity. The
   result is hard-linked to
   `target/andl/managed/providers/andlang_NAME-DIGEST.dylib` (`.so` on Linux,
   `.dll` on Windows), whose name holds the first 16 characters of
   its SHA-256. No provider file is ever written twice or changed in
   place. Before looking up a provider, the driver checks that the native
   files in the generated crate match the paths and bytes used for the
   Rust projection. It keys and compiles the same snapshot. It also checks
   the generated `Cargo.toml`, `build.rs`, `src/lib.rs` and interface JSON
   against the producer's bytes before storing or reusing a provider.
   It checks those four files of every generated crate again under the
   target lock and after Cargo runs. A mismatch stops the launch. A library
   that needs a Rust dependency must use the static export. The managed provider has no
   way to link that dependency. It also refuses `@link`, and a `CC` whose
   options change struct layout or calls (`cargo-export.md`). The files
   `CC` hands to the linker are inputs of the provider.

   A generated crate holds no links. If the crate directory has one where a
   file or directory belongs, the driver refuses it and leaves what the
   link names alone.

   The driver validates each manifest from the captured bytes. Each `path`
   dependency is folded from the manifest's snapshot-relative directory,
   absolute, drive-letter, backslash, and escaping paths are refused, and
   the folded destination's `andlang.toml` must itself be in the snapshot.
   The manifest name is matched exactly: a differently cased name is an
   alias, not a manifest, and a `provider` entry with a `path` is not a
   captured Andlang package. After the build the generated crate is re-read
   and compared, by path and digest. If the source set or any byte changed,
   the build fails before publication, naming the first changed path, and no
   provider is stored under the stale key. This check covers the generated
   crate only: it does not re-read the Andlang package the crate was
   generated from. A run launches the provider built from the sources it
   read at its start. An edit to a library after that, even while Cargo
   runs, is used by the next run. An edit made and reverted between the two
   samples is not seen, as with every other sampled check.
3. **Decide whether Cargo has anything to do.** The driver hashes everything
   Cargo reads that it can name:
   - the workspace's `Cargo.toml` and `Cargo.lock`, even when the root
     has no package of its own;
   - each local package except `.git/`, managed library trees, the target
     and build directories Cargo reports, and a `target` directory beside a
     `Cargo.toml`. Any other `target` is hashed, since `tests/target/` can
     be a test.
     For a link to a file the digest includes the resolved path and bytes;
   - the `Cargo.toml` in every directory above a local package, and the
     manifest and lockfile of a workspace it names with
     `package.workspace`. A path dependency can inherit its version from
     a workspace other than the program's;
   - the Rust side of each managed crate (`Cargo.toml`, `build.rs`,
     `src/lib.rs`, `andlang-interface.json`), and not its Andlang sources;
   - `rust-toolchain*` and Cargo settings in the program's directory and
     above, plus the configuration in Cargo's home. Cargo prefers `config`
     over `config.toml`. A Cargo home the driver cannot determine prevents
     skipping. A config with `include` does too, and the program is then not
     launched, since its `[env]` may be incomplete;
   - the driver itself, by path, modification time, size and inode, so
     any other driver goes back to Cargo. Each generated build script
     watches it too, but Cargo compares only modification times, and does
     not rerun the script for a driver older than the script's last run;
   - the command `ANDLANG` names, by the path it leads to and the same
     three values. It may be a launcher for the driver;
   - the path and contents of rustup's `settings.toml`, or its absence.
     A change of default toolchain or directory override can change
     what runs without changing `PATH`;
   - the `CARGO*` and `RUST*` variables and `PATH`, except rustup's
     bookkeeping (`RUST_RECURSION_COUNT`, `RUSTUP_TOOLCHAIN_SOURCE`).

   The file digest is combined with the values of the variables Cargo
   actually read, so a change to one of those variables rebuilds and
   a change to any other does not. After Cargo runs, the driver reads
   the names from the dep-info files of the artifacts Cargo reported
   and from the `rerun-if-env-changed` lines of build-script outputs.
   It drops `PATH`, `CARGO*`, `RUST*` and `ANDLANG_MANAGED`, which the
   file digest already covers or the driver itself sets. Variable
   names keep the exact case Cargo wrote them in, including lowercase
   and Unicode, on Unix, where lookup is byte for byte. On Windows,
   where names have no case, ASCII letters fold by character before
   the drop and before recording, so a name written `Path` matches
   `PATH`. Lookups and duplicates use Windows' own ordinal comparison,
   which also ignores the case of other letters. Each name is
   recorded in the state file, with its value hashed into the
   combined digest, or marked absent. Absent and empty are different
   inputs. The driver then looks the names up again on the next run
   and rebuilds if any value has moved. The names are accepted only
   from a stream that ends in a successful `build-finished`. A report
   without that end, or with a message that cannot be read, stops the
   launch. So does a report that lacks a program or test that
   `cargo metadata` lists for the chosen packages. Without `-p` those are
   the workspace's default members when the program is at the workspace
   root, and otherwise the program's own package. The driver does not
   look for a target with `required-features`, which Cargo skips when they
   are off, or for a package that `-p` gives as a URL or a pattern. Invalid
   dep-info prevents a skip on the next invocation.

   Cargo keeps its own copy of what a unit's dep-info says, so it also keeps
   a unit whose dep-info was edited since. After each build the driver notes
   the digest of each reported unit's dep-info in `.andlang-dep-info` in the
   build directory, with the time the unit's compilation started. If Cargo
   kept a local unit whose dep-info does not have the noted digest, or whose
   note is damaged, the driver launches nothing and gives the `cargo clean`
   command for the package, with `--release` for a release build. A source
   that the edit removed could have changed unseen. The sources of a registry
   or Git package are fixed, so for one of those the driver launches the build
   but records no skip, and the next run asks Cargo again. It does the same if
   it cannot write a note. When it later reads the dep-info for the inputs, it
   checks that the file still has the digest it compared.

   A kept unit with no note, or with a note for another start time, is noted
   as the driver finds it. The dep-info of a `cdylib` or an MSVC program can
   have a name without a hash, which does not say which unit wrote it. For
   those the driver takes the latest start time of any unit of the package in
   that profile. So a rebuild by plain Cargo is not taken for an edit, but an
   edit goes unnoticed if another unit of the package was compiled after the
   note.

   The state file starts with its format and a SHA-256 of the rest. It names
   the program directory it was written for, and the command, profile and
   targets. Each record is one line, with a backslash or line break in a path
   escaped. A file that has a second program, selection, input digest, target,
   build directory or workspace is taken as empty. A file that is damaged or
   in another format counts as absent, and the driver asks Cargo.
   Skipping one bad record could drop a test. Of a file copied from another
   checkout, or from another profile or binary of this one, only the records
   of the sources Cargo last used are kept, with their paths relative to the
   program directory, and the driver asks Cargo. The same goes for a file in
   the format before this one, which did not name the command. A copied
   target directory keeps Cargo's own records too, so an edit in the copy
   that sets an old modification time is still refused.

   If that combined digest equals the one recorded after the last successful
   Cargo build, and its executables are still the files Cargo made then
   (same modification time, size and inode), Cargo is not started. The
   second condition matters: plain `cargo run` replaces the same file with a
   static build, which must not be launched as the managed one. Otherwise
   the driver runs `cargo build` (or `cargo test --no-run`) with
   `ANDLANG_MANAGED=1` and `--message-format=json-render-diagnostics`, takes
   the executables from Cargo's messages, and learns the local packages from
   `cargo metadata --offline`. Cargo's `[env]` table can force
   `ANDLANG_MANAGED` off, which links the static archive into the program.
   The driver sees that archive in Cargo's messages and refuses to launch.
   The driver records the paths it hashes before the build. It checks the
   digest again afterward. If the two differ, or an input can no longer be
   read, the run fails. It launches nothing and keeps the previous launch
   manifest and state. An edit reverted between samples can go undetected.
   The driver learns variable names from Cargo's messages and dep-info
   files, using the values captured before Cargo ran, plus the effective
   `ANDLANG` the build was handed. A different workspace, target directory
   or list of local packages after the build fails the run the same way. If
   the names cannot be read, the driver launches the build but records no
   digest, and the next run goes back to Cargo. It still checks every local
   source it can find for an edit that Cargo missed, and refuses to launch
   if there is one. It also refuses if Cargo kept a local unit whose
   dep-info or start time cannot be read, and names the package to clean.
   If two units made equal files, the hard link Cargo made tells which one
   it used. Where Cargo copies the file instead, as on macOS, the driver
   refuses a kept unit and names the package to clean. If it finds no
   dep-info file for what Cargo reported, it launches without this check of
   that unit and records no digest. An input that exists but cannot be read stops the launch,
   because Cargo compares only its time. The driver
   checks the paths in rustc dep-info and the `rerun-if-changed` directives
   too. Relative rustc paths start at the workspace root. A build script
   names files relative to its package. Rustc can read files generated in
   the same package's `OUT_DIR`. The driver records their SHA-256, and a
   change to one runs Cargo again. The exception is
   `andlang_identity.rs` when it holds the fixed text of managed mode: a
   plain `cargo check` later writes the static archive's digest there and
   leaves the managed program alone. The program's own time, size and inode
   show whether it was replaced. An
   explicit watch in `OUT_DIR` still needs pre-build evidence. `Cargo.lock`
   fixes the sources of a registry or Git package, so the driver does not
   hash them. Local files must match the paths hashed before the build. The
   driver collapses repeated separators and `.`. It resolves `..` unless a
   link makes the result another file. Such a path, a missing watch, a case
   alias or an input in an excluded library sends every run to Cargo. The
   driver also checks ancestor `Cargo.toml` files. A parent can add a
   package to a workspace without changing anything inside the package.

   Cargo watches directories recursively. A local directory watch sends every
   run to Cargo, and so does the implicit package watch when a local build
   script emits neither kind of `rerun-if` directive. Cargo compares only
   times, so the driver also checks the files inside for an edit with an old
   modification time, and refuses to launch if there is one. A build script
   may write a file it watches. If that file changed while the script ran,
   the driver cannot know what the script read, so it launches the build but
   records no digest. If it changed after the script ended, the driver
   refuses to launch. The driver also asks Cargo
   to expand workspace member globs on every run. A new match can add a
   package without changing any previously known file. Explicit member lists
   can reuse the saved roots. If the driver cannot read the workspace
   manifest, it runs Cargo.

   On the very first run the driver asks `cargo metadata` for the local
   packages before taking the digest, so the second run can already skip
   Cargo. If the saved evidence does not justify a skip, the driver asks
   again. A change to an ancestor manifest can move the build to another
   workspace or target directory. The driver locks the saved target before
   it hashes anything. If the target moved, it locks the new one and hashes
   again, so an edit made during the wait is seen. If a package tree cannot
   be read, or it contains a directory link, the driver runs Cargo every
   time. It never descends into directory links, which can loop.

   The dep-info files are found from `cargo metadata`, which reports the
   target directory and, when Cargo uses one, a separate build directory.
   With the default layout both are the same directory. Since 1.100 Cargo
   gives each unit a directory of its own, `build/PACKAGE/HASH/out`, with
   the dep-info beside the output. Earlier versions put the units of all
   packages in `deps/`. The driver reads both. It looks for a promoted
   binary's dep-info by comparing the binary in `target/` with the
   package's units, then with the hashed copies in `deps/`. An example
   promoted under `debug/examples/` is matched against the hashed copies in
   that same `examples/` directory. The match compares device and inode
   first, and falls back to a streamed byte comparison, so the whole binary
   is not read into memory. With `CARGO_BUILD_BUILD_DIR` set to a directory
   outside the project, the hashed copies and the build-script outputs live
   there, while the promoted binary stays in the target directory; the
   driver maps the binary's path through the two directories before looking
   for its dep-info. A layout that does not match either shape records no
   digest, and the next run goes back to Cargo. Cargo's report, metadata
   and temporary state are kept under a per-invocation directory named by
   process id and wall clock time, so two invocations share no report or
   metadata file. A drop guard removes that directory when the run ends, on
   every return path. The store locks each action key, Cargo locks its own
   target directory, and state files are written atomically. The driver
   takes the program's lock, `target/.andlang-build.lock`, then each
   library's export lock, `target/.cargo-export.lock`, in path order.
   `package --for cargo` takes the same export lock. `clean` takes both
   locks of each package it cleans, and deletes the files last. They are
   outside `target/andl`, so deleting that directory does not free them. A
   second writer cannot replace a Rust façade between provider selection
   and Cargo reading it. The driver releases the export locks once the
   build or skip decision is complete.

   Another workspace member can build the same binary, so the driver also
   locks the target directory before checking executable stamps. If Cargo's
   build directory is a different one, the driver locks it too, since test
   harnesses run from there. All drivers lock the two in the order of their
   resolved paths. A warm run uses the saved directories. `run` releases
   these locks and the program's once the program starts. `test` holds them
   until the harnesses exit. The harnesses inherit them, so if the driver
   is killed, the next one waits until they are done. A process that a
   harness leaves running inherits them too, so after a killed driver the
   next one also waits for that process. Cargo inherits all the locks, also
   when the driver is started with a standard descriptor closed (section
   81). If a signal ends Cargo, the driver fails without unlocking, and the
   next one waits for any build script or compiler Cargo left running. A
   program started by `run` gets none of the lock files. On Windows a lock
   ends with the driver that took it, so this holds only while the driver
   runs. A harness may start a binary by its `CARGO_BIN_EXE_*` path at any
   point, so the driver checks that binary's stamp too, even though it
   launches only the harnesses. A nested managed command that would have to
   wait for a lock reports an error instead.

   Two checkouts of a program that share a build directory also share
   Cargo's units, because Cargo names a package by its path from the
   workspace root. Cargo compares only modification times, so it can keep
   what it built for the other checkout. After each build the driver notes
   in `.andlang-units` in the build directory which workspace each unit was
   compiled for. A note goes by the unit's path in that directory, so the
   workspace can rename the directory. If Cargo kept a unit noted for
   another workspace, the run is refused and names that workspace. This also
   refuses a unit whose sources are the same in both, since it can hold the
   other checkout's paths. A note also says where the build directory was.
   In a directory that has moved or was copied since, as with a copied
   checkout, a note for another workspace does not count. A unit that Cargo
   built without the driver has no note. A unit with no note that counts is
   accepted in a build directory inside the workspace. In one outside it,
   another checkout may have built the unit, so the run is refused and
   names the package to clean. The driver does not notice if plain Cargo in
   another checkout was pointed at this workspace's own build directory. A
   build directory only for managed builds would rule that out, but every
   registry dependency would then be built once more for each checkout.

   The driver needs `cargo metadata` before the build, to know which target
   to lock, and after it, to know which generated crates the program uses.
   It asks offline first. Cargo's cache can lack a package that only another
   platform uses, so if that fails the driver asks again without
   `--offline`. If that fails too, the run stops with Cargo's message and
   launches nothing. Independent Cargo builds do not participate in this
   locking.
4. **Publish.** The driver first makes a private hard link in `runs/` for
   each provider and checks the SHA-256 of its bytes again, since build
   scripts have run since it was selected. After that succeeds,
   `target/andl/managed/current.launch` is replaced in one rename. A failed
   build publishes nothing and launches nothing; there is no falling back to
   the last good build.

   The driver also compares Cargo's report with the targets that `cargo
   metadata` lists. If the report leaves out a program or test that the
   command asked for, the run stops, names it, and publishes and launches
   nothing. A target with `required-features` is not checked, because Cargo
   skips it when they are off. Neither is a package that `-p` gives as a URL
   or a pattern.
5. **Launch.** Each run gets its own manifest,
   `target/andl/managed/runs/PID-N.launch`, named to the program by
   `ANDLANG_LAUNCH_MANIFEST`, and removed when the program exits. Two
   programs started a moment apart therefore keep the builds they were
   given, even if a publication happens between their launch and their
   first call. For `test`, each test executable is run in turn with its
   own manifest. These manifests name the private links, while
   `current.launch` names the published files in `providers/`. The driver
   removes the links after the last executable exits or on error.

   Plain Cargo does not take the driver's locks, so just before each start
   the driver checks that the executable is still the file the build left,
   by its inode, size and modification time. If it is not, the run stops
   with exit status 2. A replacement between that check and the start is
   not seen.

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
   the manifest. A file this read finds changed is never passed to
   `dlopen`, so none of its initializers run;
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
already change what runs. Step 4 opens the file by its path again, so a
file replaced between the two steps is loaded unchecked. The driver never
writes to a provider file it has published, and the program gets a link of
its own to it, so only another program writing there can do that.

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
- **Interrupted publication:** the driver is sent a kill at six points
  spread across a run after an edit, and each must end it. If the driver
  finishes first, the edit is undone and tried again with a shorter wait.
  After each kill, `current.launch` is the old selection or the new one,
  whole, and names a provider whose bytes match its digest, and the next
  run shows the edit. Section 90 kills it at two known points: with Cargo
  done and nothing published, and with the program started. The first
  leaves the old selection and the second the new one. The program left
  running by the second loads the library it was started with.
- **An edit during the provider build:** section 20 holds the compiler
  before it reads any source, edits the generated crate, and resumes.
  The build fails before publication, names the changed path, and no
  provider is stored under the old key; resuming after the edit and
  restoring the input each give the matching answer, and a clean store
  agrees. The restore runs in a fresh target directory, so it is built
  and the repeat in the same target directory hits the entry just
  stored. The same race is run against the static archive path, and
  there the staged build is shown to publish the original answer when
  the live source is edited at the first barrier and restored at the
  second, before the wrapper returns, built not hit. The managed
  second-barrier run is the same shape: the edit and restore happen
  while the compiler is held after it returns, and the provider is
  published from the staged snapshot.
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

Section 16c checks one program that uses both `env!` and `option_env!`. Its
build script declares a third variable with both forms of
`rerun-if-env-changed` and reads a fourth with `env!`. Each change rebuilds
on its own and the repeat skips. The test removes the optional variable from
the child's environment, then sets it to an empty string, then to a nonempty
value. Each step rebuilds once. An unrelated variable starts no Rust tool,
and a private Andlang edit shows the new area with no Cargo or rustc. Plain
`cargo run` on the same program rebuilds on the same variables. A wrapper
edits a source file after the real Cargo returns. That run fails without
launching, and the next run compiles the edit. With an explicit host target
and `CARGO_BUILD_BUILD_DIR` outside the project, the driver finds the
dep-info for host and target units and skips on repeat. Two binaries
selected with `--bin`, both defined before either warms, keep separate
records: a change to only the unselected binary's variable starts no tools
for the selected one, and the unselected binary rebuilds on its own set. A
library-only variable and a build-script variable each change the selected
binary's answer. A `cargo test --no-run` builds an example that exits 9. The
driver launches only the test harnesses and skips Cargo on a repeat.

Sections 21 through 23 check external files in `include_str!` and
`rerun-if-changed`, overlapping launches with different `env!` values
from the same directory and from two workspace members, and separate
records for `--bin p-foo` and `-p foo`.

Sections 26 through 29 check a declared input inside an excluded library,
a change to `[env]` in Cargo's home, a registry dependency during a private
provider edit, and two consumers sharing a crate across a signature change.

Sections 30 and 31 replace a harness's auxiliary binary with a static
build and watch a directory containing an excluded native tree. Sections
33 through 36 check lock contention from a harness and a build script,
a script with no rerun directives, and a new test in a workspace member
that matches a glob. The two workspace members in section 22 use separate
export locks so the test observes contention on the target lock itself.

Sections 38 through 41 change a source while Cargo runs, spell an
excluded input with two separators, add a missing watch and change the
workspace above the package. Section 43 watches a file in `OUT_DIR`.
Section 44 changes the generated Rust and JSON during a provider build.
Neither change may publish a provider. Section 45 switches rustup defaults
in an isolated home when rustup is installed. Section 46 calls a function
from an imported module in both managed and stock builds. Section 47
changes only the version a path dependency inherits from another workspace.
Section 48 adds `@link` to the library and then to its dependency; the
managed run refuses both before Cargo starts. Section 49 imports a 24-byte
struct under the name of a 1-byte one. Neither struct is mirrored under
that name, and the functions that use it are left out. Section 50 replaces
a generated crate between its build script and rustc, which must fail the
build, and calls C functions whose names Rust reserves.

Section 51 copies a checkout with its state, edits a copy and sets an old
modification time, damages a state file, and adds a failing test in
`tests/target/`. Section 52 puts links inside a generated
crate. Section 53 moves the target directory while a driver waits for its
lock. Section 54 kills a driver while its harness runs. Section 55 changes
an object that `CC` names in `-Wl,` and in a response file. Section 56
replaces a provider from a build script, and section 57 turns
`ANDLANG_MANAGED` off in Cargo's configuration. Neither may launch.
Section 70 runs `cargo-andlang` with `ANDLANG` unset and `andlang` on
`PATH`.

Sections 81 to 91 cover later fixes. Run against the driver from before
those fixes, each fails at least one check, except section 90 (described
above), which passes there too and guards what already worked. The others
check these:

- 81: a driver is killed while the script it runs as Cargo is still open.
  The next driver waits for that script at each of the three locks
  (`.andlang-build.lock`, `.cargo-export.lock` and `.andlang-launch.lock`),
  then runs its own build. It repeats this with the driver's standard input
  closed, and at the first lock with its standard output closed. Section
  102 kills a driver at the first lock with a build script still running.
- 82: an object that `CC` names is replaced after it was hashed. The build
  is refused, and the first object still gives its own value afterwards.
  One replaced while the inputs are still being hashed is hashed again and
  used, and its archive is not reused for the first object.
- 83: a library named with `-L` and `-l` inside `-Wl,` is an input, so a
  new archive at the same path reaches the program.
- 84: a build script that starts `andlang cargo run` is refused even when
  Cargo's configuration sets `ANDLANG_MANAGED` to `0`.
- 85: a Rust source edited and given an old modification time is refused,
  since Cargo would keep the old program. After `touch` the new one runs.
- 86: `andlang cargo test` says which package's doctests it does not run,
  also when it skips Cargo.
- 87: the program gets the same `[env]` values as under `cargo run`, in a
  run that starts Cargo and in one that skips it. It is refused when a
  configuration has an `include`, which the driver does not read, or cannot
  be parsed. The last launch manifest stays as it was.
- 88: `andlang-managed.toml` is edited while a driver waits for its lock.
  The driver uses the edited file.
- 89: a generated crate the program depends on but does not list in
  `andlang-managed.toml` is refused, naming the crate and the file.
- 91: a header with `$` in its name is an input of the provider.

Sections 96 to 103 cover a third:

- 96: a source link is pointed at another file with an old modification
  time. The program Cargo kept is refused until the source is touched.
- 97: the same for a file in `OUT_DIR` changed with its time kept.
- 98: two checkouts share a target directory. The second is refused, naming
  the first, and runs its own program once it has its own directory. A
  library left by another checkout's failed build is refused too.
- 99: two programs with separate target directories share a build
  directory. The second waits, and each runs its own harnesses.
- 100: a managed command that `cargo metadata` starts is refused, since it
  would wait for its own parent. The outer command still runs its program.
- 101: the same for a package command started while a crate is verified.
- 102: the driver, Cargo or both are killed while a build script runs. If
  only Cargo was, the first driver fails. The next driver waits for the
  script each time.
- 103: a run of a package with two binaries is refused each time until
  `--bin` names one. That one runs, and runs again without Cargo.
- 104: a workspace member glob, or a build script that names no inputs,
  sends every run to Cargo. A source edited and given an old modification
  time is still refused.
- 105: `cargo metadata` fails, always or only after the build. Nothing is
  launched. If it fails only with `--offline`, the program runs.
- 106: `clean` runs while a crate is verified. It waits, and so does a
  second package command. With nothing running it leaves no `target`.
- 107: none of the files a program has open is one of the driver's locks,
  after a build or without one. As a control, the program opens each lock
  above descriptor 255 and a child that inherits it reports it.

Sections 119 to 123 and 130 to 132 cover a fourth:

- 119: a procedural macro prints while Cargo reports. Its text is shown and
  the program runs.
- 120: a build script writes a file it watches, by name, through a watched
  directory or through the package watch. Three runs in a row start the
  program. A source edited after it was compiled is still refused.
- 121: the `target` directories of two libraries are links to one directory.
  The driver takes that lock once and does not wait for itself.
- 122: a run is refused, or its driver is killed while Cargo goes on. What
  Cargo built is still noted as that checkout's, and another checkout with
  the same target directory is refused.
- 123: a file included through `..` is an input. An edit with an old
  modification time is refused. If the path goes through a link, every run
  goes to Cargo.
- 130: a program with a Git dependency starts without Cargo, also after a
  private Andlang edit. A new locked revision is built.
- 131: a file inside a watched directory is edited and given an old
  modification time. The run is refused until the file is touched.
- 132: a plain `cargo check` between two runs does not send the second to
  Cargo. A plain `cargo build` does, since it replaces the program.

Section 135 covers output directories and one name:

- The output directory is `tests/integration`. A failing test added there
  runs, since such a directory is never skipped.
- The output directory is in the package but named through a link. The
  second run is still skipped.
- A file stands where the last run's output directory was. The next run,
  with another directory, starts the program.
- A program sets a cfg named `andlang_managed` itself, and runs.

Sections 136 to 140 cover links, removals and libraries of two types:

- 136: the crate's directory, the directory above it or the providers'
  directory is a link. The run is refused and the files behind the link are
  kept. Pruning leaves seven old providers and every file that is not one.
- 137: a package's own library is also a `cdylib` or a `staticlib`. Another
  checkout with the same target directory is still refused, and so is an
  edit with an old modification time.
- 138: a file is removed below a directory a build script watches, and that
  directory given an old time. The old program is not started.
- 139: a package holds a link to a directory, and its build script names no
  inputs. Every run goes to Cargo, and an edit with an old time is refused.
- 140: the target directory is a link, which is pointed elsewhere while a
  driver waits for the lock behind it. The driver then waits for the lock in
  the new directory too. A driver changed not to resolve the link again
  built in the new directory while another run held that lock.
- 149: plain Cargo built one checkout in a target directory outside both.
  The other checkout is refused, naming the package to clean, and then runs
  its own program. A plain build in a checkout's own directory is accepted.
- 150: a file the driver has to compare across the build cannot be read.
  Cargo is not started and nothing is launched. When the state file cannot
  be written, nothing is launched and the last launch manifest stays. The
  same holds when Cargo keeps a unit whose dep-info is gone.
- 158: the debug state is copied over the release one. The release run asks
  Cargo and starts the release program. The state of one binary copied over
  that of another does not start the wrong one. Then the line that names a
  variable is deleted from a program's dep-info. Cargo keeps the program, and
  the driver refuses it each time and names the package to clean. A run with
  another value of the variable rebuilds it. A release run is refused the same
  way, and the command it gives cleans the release build. A data file deleted
  from the dep-info and edited with an old modification time is refused too. A
  `cdylib` that plain Cargo built again is accepted.

`tests/process-env` spawns itself to check Unicode names and values,
inheritance, variables the parent set after it started, redirected files,
an empty environment, arguments with spaces, quotes and backslashes, and
both output streams sent to one file. On Windows it also checks replacement
and removal with different case, and that a child gets no handle but its
standard streams. The Unix Cargo script runs it before the consumer tests,
and `windows.yml` has a step that builds and runs it.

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
- An in-place Rust toolchain update under the same channel name can go
  unnoticed. Use `--cargo` after a toolchain update. Keep the Andlang and
  native toolchains fixed for the duration of a build.
- The tracked variables are the ones Cargo's dep-info and build-script
  outputs name. A variable a build script reads without naming it, or
  that a crate reads through a path Cargo does not report, is not
  tracked, and a change to it does not rebuild.
- The program must depend on the crate at the path `package --for cargo`
  uses. A crate taken from a registry cannot be switched to managed mode
  without a `[patch]`.
- Provider files in `target/andl/managed/providers` are pruned to the
  current selection and the seven newest others. Pruning leaves private
  links alone, including those for libraries not yet loaded. Killing the
  driver can leave links and manifests in `runs/` until manual cleanup
  after the programs have exited.
- A signal sent only to the driver leaves the program running. A program
  that has not loaded its library yet fails if `clean` runs in its
  directory, and so does a process that outlives the program and loads the
  library later (issue #190).
- `test` starts the test programs in the order their compilation finished,
  not in Cargo's order (issue #188).
- The driver trusts a state file that names the same program directory and
  selection and whose SHA-256 matches its contents. An older one put back
  whole is accepted.
- The driver trusts the dep-info of a kept unit that has no note for its
  start time. That is so if plain Cargo built the unit, if a driver from
  before these notes did, if the driver was killed before it wrote the note,
  if the note was deleted or not copied with the build directory, or if
  Cargo's `invoked.timestamp` for the unit was changed. For dep-info whose
  name has no hash, it is also so if another unit of the package was compiled
  since the note. If the dep-info was also edited, a variable or file the edit
  removed is not tracked until the unit is built again.
- Plain Cargo does not take the driver's locks. It writes a unit's start time
  before it compiles and the dep-info after. If it compiles a unit while the
  driver writes the notes, the note can pair the new start time with the old
  dep-info. The next run then refuses the unit until it is cleaned as the
  message says.
- `andlang cargo` takes only the options listed under "Commands". It has no
  option for features, a profile, a target, a manifest path or a test name,
  so a binary whose `required-features` are not on by default cannot run in
  managed mode.
- A change to a file's permissions alone can stop a selection that has no
  record of that file yet: the file's change time is then newer than the
  unit Cargo kept, and the driver cannot tell that from an edit. The message
  names the file, and `touch` on it clears the refusal.
- The files of a registry or Git dependency are taken as fixed by
  `Cargo.lock`. An edit made by hand inside Cargo's own copy is not noticed.
- Every file of the local packages is hashed on each run. That is cheap for
  a small program. A large workspace would want modification times first.
