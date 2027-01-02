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

On the first run after upgrading to `andlang-state-14`, the driver ignores
older state files, which lack the compiler's `cfg` values, and asks Cargo to
build. Cargo may keep a local package built by plain Cargo or by an older
driver that left no record of its inputs. If the driver refuses to start
the program for that reason, run the `cargo clean` command it prints from
the same directory, then repeat the managed command. For a release build,
keep `--release` in the clean command. `--cargo` alone lets Cargo keep
the same package.

There is no `andlang cargo build`. A managed program needs the launch
manifest the driver gives it, so one built and then started by hand would
stop at its first call into a library ("The loader"). `cargo build` builds
the static program, which starts anywhere.

When `run` selects one package, it uses that package's `default-run`
from Cargo metadata unless you name a binary with `--bin`. The driver
passes the name to `cargo build --bin`, so a disabled default fails
instead of starting another program. It does not choose between packages
by their defaults. Changing the manifest invalidates the saved choice.
The first implicit run ignores records made before this selection rule.

`-p NAME` selects a package of a Cargo workspace, and may be repeated;
`--lib` tests only the libraries. Both are passed to Cargo, and each
selection keeps its own record of what Cargo last built, so switching
between selections never launches another selection's executables. In a
large workspace they keep a test run from building every package's tests:
`tests/workloads` runs three packages of real-disunity's 33.

`andlang cargo test` runs the executables built by `cargo test --no-run`,
then runs one `cargo test --doc` for the same package selection when Cargo
reports doc tests. It skips doc tests for `--lib` and for packages with
them disabled. A library with `test = false` can still have doc tests, and
a package with doc tests does not need a test harness. Harness failures
return before Cargo starts the doc tests. Doc-test failures return Cargo's
status. The doc-test command uses the same target directory, profile and
`-p` selection as the build, so Cargo reuses those artifacts when sources
remain unchanged. If a source changes after the driver's build and before
the doc tests, for example because a harness writes it, Cargo rebuilds that
unit and the driver has no record of what it was built from. The next
managed run then refuses to launch, and its message names the
`cargo clean -p NAME` to run first. A source that changes after Cargo has
compiled it for the doc tests makes the next managed run start Cargo again.

If `cargo build` or `cargo test --no-run` exits with an error, the driver
returns that exit code (101 for a Rust compile error). It does not start
a program or test harness left by an earlier build.

`cargo-andlang` is a small installed program, `PREFIX/bin/cargo-andlang`,
that Cargo finds on `PATH` for `cargo andlang`. It runs `andlang cargo` with
the same arguments, finding `andlang` the way a crate's build script does
(`ANDLANG`, or `PATH`), so the work is done once, in `andlang-build`. Run
from the Rust program's directory, which holds both `Cargo.toml` and
`andlang-managed.toml`. The driver requires a regular local manifest so
Cargo cannot search upwards and read unchecked dependency manifests:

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
   changed and removing the ones that are no longer generated, but only when
   the old `Cargo.toml` include list names them. An unlisted file under
   `andlang/` or `andlang-deps/` stops the update and stays in place. An
   unchanged file keeps its bytes and modification time.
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
     skipping. A config with `include` is refused before any Cargo command or
     state write, since the driver does not read included settings;
   - the driver itself, by path, modification time, change time, size and
     inode, so any other driver goes back to Cargo. Each generated build
     script watches it too, but Cargo compares only modification times, and
     does not rerun the script for a driver older than the script's last
     run;
   - the command `ANDLANG` names, by the path it leads to and the same four
     values. It may be a launcher for the driver;
   - the path and contents of rustup's `settings.toml`, or its absence.
     A change of default toolchain or directory override can change
     what runs without changing `PATH`;
   - the `CARGO*` and `RUST*` variables and `PATH`, except rustup's
     bookkeeping (`RUST_RECURSION_COUNT`, `RUSTUP_TOOLCHAIN_SOURCE`).

   The file digest is combined with the values of the variables Cargo
   actually read, so a change to one of those variables rebuilds and a
   change to any other does not. After Cargo runs, the driver reads the
   names from the dep-info files of the artifacts Cargo reported and from
   the `rerun-if-env-changed` lines of build-script outputs. It drops
   `PATH`, `CARGO*`, `RUST*` and `ANDLANG_MANAGED`, which the file digest
   already covers or the driver itself sets. Variable names keep the exact
   case Cargo wrote them in, including lowercase and Unicode, on Unix, where
   lookup is byte for byte. On Windows, where names have no case, ASCII
   letters fold by character before the drop and before recording, so a name
   written `Path` matches `PATH`. Lookups and duplicates use Windows' own
   ordinal comparison, which also ignores the case of other letters. Each
   name is recorded in the state file, with its value hashed into the
   combined digest, or marked absent. Absent and empty are different inputs.
   The driver then looks the names up again on the next run and rebuilds if
   any value has moved. The names are accepted only from a stream that ends
   in a successful `build-finished`. A report without that end, or with a
   message that cannot be read, stops the launch. So does a report that
   lacks a program or test that `cargo metadata` lists for the chosen
   packages. Without `-p` those are the workspace's default members when the
   program is at the workspace root, and otherwise the program's own
   package. Step 4 gives the exceptions for `required-features` and `-p`.
   Invalid dep-info prevents a skip on the next invocation.

   Cargo keeps its own copy of what a unit's dep-info says, so editing the
   `.d` file need not trigger a rebuild. The driver notes each unit's start
   time and a digest in `.andlang-dep-info` in the build directory. The
   digest covers the dep-info, any program and every output the dep-info
   names, because Cargo links a library it kept into a new program.
   `Cargo.lock` fixes the sources of a registry or Git package, but not the
   library made from them, so its units are noted and checked too. A
   checksum covers both fields and the unit's path relative to that build
   directory. It normalizes redundant separators and `.` components without
   resolving links or cancelling `..`, so equivalent Cargo spellings use the
   same note identity and moving the build directory does not invalidate
   notes. The driver validates it before treating a newer timestamp as a
   rebuild, so copying another unit's intact note cannot turn an edit into a
   rebuild; fixed-source units and ordinary Cargo rebuilds retain their
   existing handling.

   If Cargo kept a unit, an inaccessible note directory, a damaged note, a
   missing start time, a start earlier than the noted one or a digest
   mismatch stops the launch. For a local unit, so does a missing note or
   one for an earlier start. A registry or Git unit is then compared with
   Cargo's own records, as described below. A source the edit hid could have
   changed without a change of time. The driver gives the `cargo clean`
   command for the package, with `--release` for a release build. This also
   applies to notes without checksums from development builds. After a
   failure to write a dep-info note the program runs, but the next
   invocation asks Cargo again. A failure to write an ownership note,
   described below, is reported and leaves the run's record in place, but it
   does not by itself send the next invocation to Cargo.

   If the driver cannot prepare `.andlang-dep-info`, restore access to the
   build directory by fixing its permissions or ownership, or removing an
   obstructing path, before rebuilding. `cargo clean` alone does not restore
   access to that directory.

   The driver keeps a slot for each artifact in Cargo's report, even when it
   cannot find the file. When it reads dep-info for inputs, the path and
   digest must match that artifact's slot. If the first pass finds no
   dep-info path for a unit, or cannot read the file, the run is refused,
   whether Cargo kept the unit or just compiled it. If the second pass finds
   no path or another digest, a kept local unit is refused. For any other
   unit the program runs, and the next invocation asks Cargo again. Each
   `compiler-artifact` must include a boolean `fresh`; absent or malformed
   values are report errors, not evidence that Cargo rebuilt a unit. Legacy
   Cargo can report an example test harness directly under
   `debug/examples/NAME-HASH`; its sibling `.d` is used as-is, rather than
   treating a hyphen in `NAME` as a promotion boundary.

   The note names the unit by the path Cargo reports relative to its build
   directory. For a promoted executable, its note digest also binds the
   streamed contents of the reported executable to the raw dep-info digest;
   the second input pass still compares the raw dep-info digest. A different
   executable cannot use the same unit's note for that compilation. A second
   Cargo build can promote a different unit with its own valid note. Before
   writing the unit's notes, the driver checks that the executable's change
   time is no later than the last write to Cargo's report. It checks again
   before saving state, along with the executable's stamp. For a newly
   compiled local program the unit's start must fall between the run marker
   and the report time. Otherwise the driver refuses the launch before
   writing either note for that unit. The same holds for a new library whose
   start time can be read. These checks need the unit's dep-info path. A new
   program without one is refused in any case. An older variant cannot
   receive the new program's note just because its bytes match.

   Before noting a unit it saw Cargo compile, the driver checks the change
   times of the dep-info, of the links in its path and of a local unit's
   outputs against the report time. If one changed later, the unit gets no
   note. The driver checks every promotion before it writes any note. If one
   fails, or the report is cut short, malformed or not UTF-8, no unit of
   that build gets a note.

   A kept local unit with no note for its start is refused, so a retry
   cannot accept what an earlier run rejected. This also covers a driver
   that was killed before it wrote the notes, and a unit that only plain
   Cargo compiled. No time can stand in for the note: an edit can be older
   than the end Cargo recorded, and that record can be touched. The price is
   one `cargo clean -p` after plain Cargo has compiled a local package that
   the managed build then keeps. The message gives one command with all the
   packages. The checks cannot detect an edit made before the report's last
   write, or times the filesystem cannot distinguish.

   Replacing the file or a directory along a noted path with a link does not
   give the unit a new note. The driver refuses a link at
   `.andlang-dep-info`, `.andlang-units` or `.andlang-sources` before using
   what is there. Linked build roots and moved build directories remain
   valid. A noted unit remains evidence if its dep-info output rule is
   edited away, so a missing unit takes precedence over a byte copy in
   either layout. Check-only artifacts and libraries do not count as missing
   executables. For a kept registry or Git unit with no note for its start,
   the driver compares the dep-info with the copy Cargo made when it
   compiled the unit, the `dep-*` file in the unit's fingerprint directory.
   The copy's modification time must equal the unit's start, and the
   dep-info must name every file and variable that the copy does. No output
   of the unit may have changed after Cargo recorded that the unit was
   complete. If all of that holds, the driver notes the unit. If not, or if
   the copy is missing or in a format the driver does not know, the run is
   refused and names the package to clean. A start earlier than the noted
   one cannot establish a rebuild, because the newest timestamp might have
   gone missing. If a unit's dep-info is missing or unreadable at report
   time, the unit is refused. Restoring the file makes that compilation
   usable only if a note with the same start already holds the digest.

   A promoted library can be missing from a unit that never made it, such as
   one built as an rlib before the manifest asked for a cdylib. If the unit's
   dep-info is as noted, or comes from a later compilation, its output rules
   say what the unit made. If it is missing or was changed since its note, a
   rule may be gone, so the driver refuses the missing output.

   The dep-info of a `cdylib` or an MSVC program can have a name without a
   hash. The driver looks for the package fingerprint with the target's
   `dep-KIND-NAME` file, such as `dep-bin-my-app`. A `cargo check` with
   the same marker writes its own hashed `.d` and `.rmeta` files, and a
   library built with other crate types can have a hashed `.d`, `.rlib` and
   `.a`. The driver excludes those fingerprints and uses the build's start
   for source and generated inputs, ownership and dep-info. Neither touching
   the `.d` file nor building another target counts as a rebuild. If several
   fingerprints match, for example after building with different features,
   the driver cannot tell which one made the program and refuses a kept
   local unit until the package is cleaned and rebuilt. A fingerprint
   that is no longer JSON also calls for cleaning. If the driver cannot
   decode the dependency list in a JSON fingerprint or encounters another
   version of Cargo's binary dep-info, it asks for a driver update.

   The report says whether each program is a test harness. For a local
   package the driver checks that against the name of the `dep-*` file in the
   unit's fingerprint directory, `dep-bin-my-app` or `dep-test-bin-my-app`,
   and checks the reported manifest against `cargo metadata`. If either
   differs, nothing is launched.

   The state file starts with its format and a SHA-256 of the rest. It names
   the program directory it was written for, and the command, profile and
   targets. Each record is one line, with a backslash or line break in a
   path escaped. A file that has a second program, selection, input digest,
   target, build directory or workspace is taken as empty. A file that is
   damaged, in another format, or written for another program directory,
   command, profile or target counts as absent, and the driver asks Cargo.
   Skipping one bad record could drop a test.

   A script can read a file's modification time and permissions, or the
   text of a link, without reading the file. The state records these for
   each file a local build script watches, along with the script's start
   time. For a registry or Git package it records watches outside the
   package, which `Cargo.lock` does not fix. A change sends the driver back
   to Cargo. Cargo can keep a result when the file has a different time
   that still predates the script, or a link now points to a different file
   with the same contents.

   Watching `current/item` through a directory link does not watch the
   whole directory. The script can still read which directory `current`
   names. The driver records the link text and resolved destination of
   each parent link in the watched path and of the watched link itself.
   For example, if `watched` points to `current/item`, changing `current`
   redirects `watched` without changing its text or modification time.
   A directory watch such as `current/` includes the link itself. If Cargo
   keeps the script and the recorded links or metadata differ, the driver
   refuses to start the program. Touch the watched path to rerun the script.
   This also works if an older record lacks the link checks. These checks
   do not cover inode numbers. Replacing a file with a copy that preserves
   its bytes, mode and modification time can go unnoticed.

   On Windows the permission
   check uses the read-only attribute. If a kept watch exists but its metadata
   cannot be sampled, the driver refuses to start and names the path and the
   reason. For example, on Windows the driver cannot read the text of a
   symbolic link. Use a regular file and rerun the script. The script
   record also says when a watched path was absent. Moving a
   directory into place can make a file appear without changing its times,
   even outside the workspace. The driver checks for a change of parent
   while the script ran. For an external file a kept script also needs a
   record of what it read. If Cargo kept the old script result, touch
   the file and run again.

   A generated provider also watches the driver and the command named by
   `ANDLANG`, so Cargo rebuilds it when either changes. The driver identifies
   that script from Cargo metadata: its package's `links` value must be
   `andlang_<package-name>`. Only those generated-provider watches are omitted
   from the script-input check. A user build script that explicitly watches
   the driver or launcher keeps the ordinary content and metadata checks; if
   Cargo keeps its result after a backdated edit, the driver refuses to start
   the program. Touch the watched path to rerun the script. If you cannot
   touch an installed launcher, clean the package that owns the script
   with `cargo clean -p NAME`, adding `--release` for a release build.
   When the launcher is outside the package inventory, a user script's
   watch of it sends every run to Cargo, even after recovery.

   The driver opens a provider, a generated source and a manifest without
   waiting, and reads only a regular file. It writes a provider or generated
   source again if something else took its place. It refuses a manifest that
   is a pipe before it starts Cargo, and follows the manifests that one
   names by path or by a pattern for workspace members, because Cargo opens
   those before it can list their packages. Cargo expands the whole path,
   including the workspace directory. If nothing matches, it tries the
   literal path. In a pattern, `**` stands for any number of directories.
   A directory under `exclude` is
   left out unless `members` names it, or one above it, without a pattern.
   It also checks manifests in ancestor directories while locating a
   workspace, stopping at the first workspace manifest. It checks the
   lockfile of the workspace that the program's package names. Both the
   manifest check and the input inventory use `[package]`, or Cargo's
   older `[project]` table if `[package]` is absent. The driver follows
   `patch` and `paths` in Cargo's configuration files too. A configuration
   with `include` is refused before Cargo runs; a final check also catches
   an include added after preflight. It also refuses a pipe among the Rust
   sources of local packages: the root file of
   each target that the build can use, and the `.rs` files beside it and in
   the directories below. A file named `helper.RS` counts if `helper.rs`
   names the same file on that volume. A distinct `helper.RS` does not.
   For `cargo test`, a bench counts only if it sets
   `test = true`, and an integration test with `test = false` is left out.
   Cargo also builds examples. An active integration test or bench needs
   the package's binaries even when they set `test = false`. A test or
   bench disabled by `required-features` does not need those binaries.
   With `--lib` or `--bin` the root files of
   the targets left out normally do not count. One can also be a module:
   `mod helper;` in `src/main.rs` can read `src/helper.rs` even when the
   command leaves out the binary defined there. If an unselected root under
   a selected source directory is a pipe, the driver checks the selected
   root for `mod`. Even a comment containing it can cause a refusal.
   When a target requires a local feature absent from Cargo's resolved
   feature list, its root can also be left out. It still counts if it
   could be a module of another target. The driver keeps checking roots
   with dependency feature gates or incomplete feature information.
   Source preflight starts with Cargo's package selection. For `run --bin`,
   it follows dependencies from members with a matching binary. For
   `test --lib`, it starts with members that have a library. A member left
   out this way still needs regular library and build-script sources if a
   selected target depends on it. Cargo can list a build dependency even if the
   package that declares it has no build script. In that case the driver
   skips the build dependency unless another role needs it. The same
   rule applies when a `[target.<triple>.<links>]` table in Cargo's
   configuration replaces the script. The driver checks the host triple
   for build dependencies and procedural macros, and the destination
   triple for ordinary builds. If either build needs the script, the
   driver still checks its source.
   For platform-specific or optional dependencies, the driver checks the
   edges in `cargo tree`. A library listed as a workspace member need not
   be a dependency of the requested binary. A feature
   enabled only by another workspace member can put a dependency in the
   metadata graph without selecting it for this build. Cargo applies the
   host platform to build dependencies and the destination to normal
   dependencies of the program. Only `test` includes dev dependencies.
   If two packages share a name and version, the driver checks both when
   either matches. The full metadata graph still governs the build report.
   An unrelated member's target sources do not block `-p` or a default-member
   build. Workspace manifests and metadata remain checked because Cargo reads
   them to resolve that selection. For a build script, or a target at the top
   of its package, the driver checks the root file only. The driver does not
   look for a pipe that only a source names, for example in `include_str!`,
   and rustc waits for that one. Cargo also reads its records of earlier
   builds, and both write dep-info there. A `.D` pipe counts if the `.d`
   path resolves to that pipe. The driver checks the requested
   profile on the host and for the configured target. If the targets are
   unknown, it checks that profile under every target directory. An unused
   `[workspace.dependencies]` entry does not add a manifest to the check.
   The driver refuses a pipe among
   those in the target and build directories, or in place of
   `.rustc_info.json`. It has to ask `cargo metadata` where these
   directories are, and tells Cargo not to open that file for the answer. It
   refuses a lock file of Cargo's there that is a link or has a second name,
   since Cargo would wait forever if that is a lock it or the driver holds.
   These checks run before Cargo starts and do not see a file that is
   replaced later.

   `cargo test` also builds the ordinary examples. The driver expects them
   under `examples/` in the profile's directory, does not start them, and
   asks Cargo again if one is missing or replaced. A test can open a
   library example by name, so its files count even though Cargo reports
   no executable for it.

   The driver records what each unit was built from in `.andlang-sources` in
   the build directory, one file for each unit. That covers the sources of
   local units, the files a local build script watches, and the files any
   package generated in `OUT_DIR`. The file is named by a digest of the
   unit's path in that directory. Its first line is a checksum of that path
   and the rest. Each other line holds the unit's start time and an input's
   SHA-256 and path. The path is relative to the build directory, after
   `build:`, or to the workspace, if the input is inside one of them. After
   the build directory moved or was copied, a generated file that dep-info
   names in the old place is looked for in the new one, where Cargo checks
   it too. The driver writes the record after each Cargo run, also a
   failed one, for the units compiled and the build scripts started in that
   run. It leaves out a file whose contents differ from those it hashed
   before the build. The record belongs to the unit, so every selection that
   uses the unit is compared with it. A record alone does not admit a kept
   local unit, which also needs its dep-info note and ownership note. The
   driver reads the inputs again before it saves the state, because they can
   change after the record is written.

   If an input's contents differ from the record for the unit's start, Cargo
   kept the unit in spite of an edit, and the driver refuses to launch and
   says to `touch` the file. A record for another start counts as none. A
   kept local unit with no record of an input is refused the same way. For a
   unit that Cargo kept, a record that is damaged or cannot be read also
   stops the launch, and the message says how to go on. When the unit is
   compiled again, the driver replaces the record. A copied build directory
   keeps these records and Cargo's own, so an edit in the copy that sets an
   old modification time is still refused.

   If that combined digest equals the one recorded after the last successful
   Cargo build, and its executables are still the files Cargo made then
   (same modification time, change time, size and inode), and the dep-info
   files of all units, including registry and Git dependencies, still have
   the contents it recorded, Cargo is not started. This rule goes by contents, so a source that was only
   touched does not start Cargo, although plain Cargo would compile it
   again. The second condition matters: plain `cargo run` replaces the same
   file with a static build, which must not be launched as the managed one.
   Otherwise the driver runs `cargo build` (or `cargo test --no-run`) with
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
   dep-info or start time cannot be read, and names the package to clean. If
   two units made equal files, the hard link Cargo made tells which one it
   used. Where Cargo copies the file instead, as on macOS, the driver
   refuses a kept unit and names the package to clean. A unit that cannot be
   mapped to a dep-info path is refused, whether Cargo kept it or just
   compiled it. An input that exists but cannot be read stops the launch,
   because Cargo compares only its time. The driver checks the paths in
   rustc dep-info and the `rerun-if-changed` directives too. Relative rustc
   paths start at the workspace root. A build script names files relative to
   its package. Rustc can read files generated in the same package's
   `OUT_DIR`. The driver records their SHA-256, and a change to one runs
   Cargo again. The exception is `andlang_identity.rs` when it holds the
   fixed text of managed mode: a plain `cargo check` later writes the static
   archive's digest there and leaves the managed program alone. The same
   check runs the build script again and rewrites Cargo's copy of what it
   printed. The driver refuses that copy if its modification time is not the
   script's start, or if its change time is later than the end of the
   current report. The run that saw the script start records the copy's
   SHA-256 in `.andlang-sources`, and a later run refuses a copy with
   another. With no such record, as after a plain `cargo check`, the driver
   compares change times: Cargo writes `root-output` last, so a copy that
   changed after it was edited. An edit within the file system's time
   resolution of that write goes undetected. The driver also compares the
   `rerun-if` lines in the copy with the files and variables in Cargo's
   fingerprint of the script's run. When the script drops its last directive,
   Cargo can leave the old list in the fingerprint. The driver accepts the
   implicit package watch only if the saved output passes the checks above.
   A partial list or an extra directive stops the run. A unit whose script
   output is refused gets no note, and neither does any
   unit that depends on it. Putting the output back therefore does not admit
   a program compiled with the altered one. The state keeps the inputs the
   copy names. The program's own time, size and inode show whether it was
   replaced. An explicit watch in `OUT_DIR` still needs pre-build evidence.
   `Cargo.lock` fixes the sources of a registry or Git package, so the
   driver does not hash them. Local files must match the paths hashed before
   the build. The driver collapses repeated separators and `.`. It resolves
   `..` unless a link makes the result another file. Such a path, a missing
   watch, a case alias or an input in an excluded library sends every run to
   Cargo. The driver also checks ancestor `Cargo.toml` files. A parent can
   add a package to a workspace without changing anything inside the
   package.

   Cargo watches directories recursively. A local directory watch sends
   every run to Cargo, and so does the implicit package watch when a local
   build script emits neither kind of `rerun-if` directive. Cargo compares
   only times, so the driver also checks the files inside for an edit with
   an old modification time, and refuses to launch if there is one. For
   pipes and other special entries, it records the kind, permissions,
   modification time and links without opening the entry. It cannot check
   data sent through a pipe. For a kept implicit script, the driver also
   compares every current package file with that script's source record,
   regardless of modification time.
   Cargo does not notice a file that was removed from the package under the
   implicit watch. The driver records the package's files and directories
   before the build, including empty directories and their permissions.
   This inventory is deliberately wider than Cargo's package list. The
   driver cannot tell which files a script read, so it does not narrow
   the inventory with `[package] include` or `exclude`. Even removing an
   excluded file can require a new run of the script. A script can name
   its inputs with `rerun-if-changed` to avoid the package inventory.
   The driver checks the permissions of the package directory too, but not
   its time, which creating a target directory can change.
   It keeps that list even if the script removes an entry. For a directory
   watch it compares the names and kinds of entries reached through links
   too. For a dangling link the list records the link text. Replacing it
   with a link to another missing target can change what a script reads
   even if no names change. Output trees stay outside the list. If Cargo keeps the script's
   result and the list changed or its record is missing, the driver starts
   nothing. It says to `touch` the watched directory, or the package's
   `Cargo.toml` for an implicit watch, to have Cargo run the script again.

   A build script may write a file it watches. If it writes the same bytes
   with a newer time, the driver can start the program but cannot skip the
   next build. If the file appeared or changed contents while the script
   ran, the script may have read what was there before, or found nothing.
   The driver refuses to launch and names the file. A change of permissions,
   link text or an old modification time can also change what the script
   reads. If the driver sees such a change during a build, even in a
   directory reached through a link, it will not use the new metadata as
   evidence of what the script read on a retry. A new directory entry can
   share the script's start timestamp, so a retry alone need not rebuild.
   Touch the watched path or the package manifest to rerun the script.

   This covers the files the driver hashes before the build. A watched
   file outside the local packages has no digest from before the build. If
   its change time is at or after the start of the script, the driver refuses
   to launch, also when the script wrote the same contents again. For a file
   in a watched directory, Cargo can keep the script when the times tie.
   The driver cannot tell which bytes the script read, even if an earlier
   driver recorded the new ones. Touch the file and run again. A script
   can watch a file it writes in its own `OUT_DIR` if the modification time
   is newer than the start of the script. Cargo will run the script again.
   With an older or equal time, Cargo could keep a result from before the
   write, so the driver refuses even the first launch. If the file
   changed after the script ended, the driver refuses to launch. The change
   time of Cargo's copy of the output stands for that end, so an edit to the
   copy during the same run makes the end look later than it was. The driver
   also asks Cargo to expand workspace member globs on every run. A new
   match can add a package without changing any previously known file.
   Explicit member lists can reuse the saved roots. Saved roots are hints for
   reuse, not authority for preflight: before metadata the driver walks the
   manifests reachable from the current program manifest and checks the lock
   file for its current workspace. A former path dependency therefore cannot
   make an unrelated file at its old location block rediscovery or a forced
   run. If the driver cannot read the workspace manifest, it runs Cargo.

   On the very first run the driver asks `cargo metadata` for the local
   packages before taking the digest, so the second run can already skip
   Cargo. If the saved evidence does not justify a skip, the driver asks
   again. A change to an ancestor manifest can move the build to another
   workspace or target directory. The driver locks the saved target before
   it hashes anything. If the target moved, it locks the new one and hashes
   again, so an edit made during the wait is seen. If a package tree cannot
   be read, or it contains a directory link, the driver runs Cargo every
   time. It does not hash what is behind a directory link. For a directory
   that a build script watches it does look behind the links, and refuses an
   edit there with an old modification time. It leaves out no name there, not
   even `.git`, but it does leave out the output directories of Cargo and of
   the driver. A build writes to those after the script started, so Cargo
   runs the script again. If the driver cannot read a directory inside, it
   refuses to launch.

   The dep-info files are found from `cargo metadata`, which reports the
   target directory and, when Cargo uses one, a separate build directory.
   With the default layout both are the same directory. Since 1.100 Cargo
   gives each unit a directory of its own, `build/PACKAGE/HASH/out`, with
   the dep-info beside the output. Earlier versions put the units of all
   packages in `deps/`. The driver reads both. It looks for a promoted
   binary's dep-info by comparing the binary in `target/` with candidates
   from both layouts: the package's per-unit outputs and the hashed copies
   in `deps/`. An example under `debug/examples/` uses the same comparison
   across its per-unit outputs and hashed copies in `examples/`. A plain
   MSVC executable is also a candidate. The driver prefers one unique
   device-and-inode match across these paths; without one, it accepts only a
   single streamed byte match, so the whole binary is not read into memory.
   A unique regular device-and-inode match takes precedence over unrelated
   symlinks. A symlink to a regular file still blocks a byte-copy match,
   because equal bytes do not identify which unit Cargo promoted. A dangling
   one blocks it only if other evidence says that unit was built. A
   surviving dep-info rule whose output matches a missing unit executable is
   orphaned evidence only when Cargo's exact `dep-KIND-TARGET` marker and
   nonempty `KIND-TARGET` completion file both record a completed link. A
   zero-length completion file means Cargo started but did not finish
   relinking that variant. The completion record plus the keyed prior note
   identifies a promoted executable when both its unit output and `.d` have
   disappeared. An invoked timestamp or diagnostics without a completion
   record describe an incomplete build and do not disqualify a sound byte
   match. Legacy `.d` files are enumerated too, and their rustc output
   basenames distinguish executable dep-info from similar files left by
   checks and libraries. Ambiguous matches are rejected. If
   `CARGO_BUILD_BUILD_DIR` points outside the project, hashed copies and
   build-script outputs live there, while the promoted binary stays in the
   target directory. The driver maps its path through the two directories
   before looking for the dep-info. For a layout that does not match either
   shape, the driver refuses the unit. Missing directories for an
   alternative layout are normal. A verified match takes precedence over
   unrelated nonregular siblings. If candidates exist but none is a regular
   file matching the promoted artifact, the driver launches nothing.

   A dangling link at a note path is damaged evidence. Remove or repair the
   obstructing entry before cleaning the package. Cleaning the package does
   not remove the driver's notes.

   Cargo's report, metadata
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
   resolved paths. A warm run uses the saved directories. A direct `run`
   releases these locks and the program's once the program starts. A
   runner or test harness can open a program by path later. It inherits
   the locks and the driver holds them until it exits. If the driver is
   killed, the next one waits until the runner or harness is done. A process that a
   harness leaves running inherits them too, so after a killed driver the
   next one also waits for that process. Cargo inherits all the locks, also
   when the driver is started with a standard descriptor closed (section
   81). If a signal ends Cargo, the driver fails without unlocking, and the
   next one waits for any build script or compiler Cargo left running. A
   program started directly by `run` gets none of the lock files. On Windows a lock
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
   compiled for. Units of registry and Git packages, and of path packages
   outside the workspace root, get no such note. Their dep-info notes and
   source records still apply. A note goes by the unit's path in that
   directory, so the workspace can rename the directory. If Cargo kept a
   unit noted for another workspace, the run is refused and names that
   workspace. This also refuses a unit whose sources are the same in both,
   since it can hold the other checkout's paths. A note also says where the
   build directory was. In a directory that has moved or was copied since, a
   note for another workspace counts whatever the unit's time, since a copy
   can change it. A copied or renamed checkout is therefore refused until
   the packages the message names are cleaned: its units cannot be told from
   those of a target directory moved in from a checkout with other sources.
   A run that could not note every unit leaves a record of when it began and
   when its report was last written. These times do not prove who built a
   unit, because plain Cargo can build for any checkout during a run. If a
   kept unit without a note was compiled during another workspace's run, the
   driver refuses it as possibly that workspace's. A run of this workspace
   is no evidence that the unit is its own. If the driver itself is killed,
   its record has no end time, and any later unit without a note may be from
   that run. If only Cargo is killed, the driver writes the end time but
   also keeps the open record, since a compiler Cargo started can still be
   writing. A local unit that Cargo built without the driver has no note of
   either kind and is refused, whichever checkout built it. An ownership
   note that is there but cannot be read, or whose checksum does not match,
   also stops the launch of a kept local unit.

   The driver reads the run records before it starts Cargo. If one is
   damaged, the units of its run would have no known builder, so the driver
   stops and names the file. It says to run `cargo clean` without `-p`, which
   removes the record and those units, or to use another build directory. If
   a record cannot be read, the message gives the system's reason instead.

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
   nothing. A local unit left out of the report gets no notes. If Cargo keeps
   it, the next complete report is refused until the package is cleaned. The
   run also stops if the report leaves out the library that those programs
   link, since its inputs are known only from its own artifact. From the
   libraries of dependencies it requires those that a selected package needs
   on every platform and with any features, directly or through other such
   dependencies. These include the dev-dependencies of a package under test
   and the build dependencies of a package whose build script is used. An
   integration test can start its package's programs, so the report must name
   those too. `cargo metadata` also lists optional and platform-specific ones
   that the build may not use. For those the driver reads the fingerprint of
   each reported unit, which names the units it was built with. The run stops
   if one of them is not in the report. The package that used the missing
   unit and any that depend on it get no new notes, even if the build failed.
   Putting the missing library back cannot change a program already linked
   against another copy. Each build script that the report says was compiled
   must also have a result.

   A program in the report that the command did not ask for stops the run,
   and so does one reported twice. Each program must be in the directory of
   the selected profile, under the target or build directory that `cargo
   metadata` names. If `build.target` or `CARGO_BUILD_TARGET` gives a target
   triple, the profile's directory must be in the triple's. Managed `run`
   and `test` require one compilation destination. Two names for the host
   count as one. Distinct triples stop the request before compilation,
   since the driver would have no way to choose which program to launch.
   The program's
   fingerprint must also say that it was built with a triple, or without one
   if none is given. The variables recorded for a kept unit or for a build
   script must have the values that Cargo gets in this run. The driver
   leaves out a check if it cannot tell the triple or the variables from
   Cargo's configuration. A configuration with `include` is refused during
   preflight, before Cargo runs or state is written; a final check also
   catches an include added later. The message says to move the included
   settings into that file. No unit may have a feature that `cargo metadata`
   does not list for its package, since the driver passes Cargo no feature
   option. A program of a workspace member must have the member's default
   features. `cargo test -p` can also name a dependency outside the
   workspace. Its harness has the features that its dependents ask for, so
   it may lack them. So may a library, because Cargo can build it for a
   package that turns them off.
   The check also applies to newly compiled units. A script can set a
   variable for a unit that uses its result. The driver matches that unit's
   dependencies to the script run and checks the value it emitted. The
   script cannot set a variable for its own compilation. If the compiler
   received another value, check the Cargo wrapper and configuration.
   Cargo gives rustc its own jobserver flags in `CARGO_MAKEFLAGS`. A unit
   that reads them at compile time sends every run to Cargo. The driver
   cannot infer them from its environment. A unit that fails a check gets no
   note, and neither does any unit that depends on it, so the next run does
   not accept what this one refused. For a target with `required-features`,
   the driver uses the features of the package's programs and test
   harnesses. A library built for a build script can have different
   features. If a selected member has no reported program, the driver
   checks its defaults and follows normal dependencies from the selected
   packages, including their direct dev dependencies for tests. For a
   conditional dependency the driver also checks the features of the units
   Cargo actually built. The fingerprints of the programs identify the
   libraries they use, apart from those built for build scripts. Both
   default and explicitly requested features can enable other features
   of the same package. A default that enables `side/opt` also enables
   the local feature `side` of an
   optional dependency, if defined. `side?/opt` does not. The list in
   `cargo metadata` can include features requested only by other members.
   For `alias/feature`, the driver looks up the dependency's package ID
   in Cargo's graph. A feature on another version does not count. Cargo
   can select that test when either the normal dependency or the build
   dependency requests the feature. The fingerprint of the package's
   build script identifies which conditional build dependencies it used.
   Their features do not enable the dependency's own test harness.
   Two harnesses must not name the same executable. The executable itself
   identifies the unit, even with other files listed. The unit must name
   the source of the selected package's target. Two packages can both
   have an integration test called `common`.
   A `-p` pattern selects each workspace member whose name it matches. If `-p`
   gives a URL, or a name that several packages have, the driver asks `cargo
   pkgid` which package it means. A `--bin` pattern is matched against the
   names of the programs.
5. **Launch.** Each run gets its own manifest,
   `target/andl/managed/runs/PID-N.launch`, named to the program by
   `ANDLANG_LAUNCH_MANIFEST`. It stays until the program
   and the processes it started have ended. The driver removes it then, or
   the next managed command if the driver has ended. On macOS and Linux
   these processes inherit a lock on the manifest. On Windows they inherit
   the open file, which cannot be removed while one of them has it. Two
   programs started a moment apart therefore keep the builds they were
   given, even if a publication happens between their launch and their
   first call. For `test`, the driver runs harnesses by package name, then
   target kind, then target name. Library and binary unit tests come before
   integration tests, then benches, library examples and binary examples.
   Cargo reports targets as they finish compiling, so the driver sorts
   them before saving the list.
   The first failure then stops the same run of tests on a build and on a
   repeat. Each executable gets its own manifest naming the private links.
   `current.launch` names the published files in `providers/`. When
   the driver stays the parent, it normally removes the links after the
   last executable exits. It also removes them on error. On macOS and Linux
   it keeps those that a process left running can still load. If a signal
   ends a runner or Cargo's doc-test command, the driver leaves the inherited
   locks and private files in place. A child may not have opened its program
   or manifest yet. The next managed command removes the files after the
   child releases the locks. A doc-test Cargo spawn failure is different:
   no child started, so the driver cleans up normally.

   For both `run` and `test`, the driver looks up `target.<triple>.runner`
   for the build target. An explicit `host-tuple` means Cargo's host.
   Otherwise, when no target was specified, the generated crate reports
   Cargo's `TARGET` as `ANDLANG_MANAGED_TARGET` in its build-script result.
   If the selection builds no managed crate and a runner is configured,
   specify `CARGO_BUILD_TARGET`. The driver will not guess the target.
   The variable `CARGO_TARGET_<TRIPLE>_RUNNER` (uppercase, with hyphens changed
   to underscores) takes precedence over the nearest file with that setting.
   The nearest runner replaces the whole command, even for arrays.
   The driver splits strings at spaces, tabs, CR and LF. Each array
   element stays one argument. It passes the executable path after those arguments,
   followed by the arguments after `--`. No shell interprets them.

   A bare runner name uses `PATH`. A relative path starts above `.cargo`
   for a config file and in the invocation directory for the environment.
   The driver sets `ANDLANG_LAUNCH_MANIFEST` for the doc-test Cargo, which
   keeps it over an ordinary `[env]` entry. If the entry has `force`, the
   driver turns that off with `--config`; the other entries still apply.
   The saved state records the target, not the command. A repeat reads the
   setting again without starting Cargo. If an older state lacks a target
   and a runner is configured, Cargo runs once to supply it. A missing
   runner fails the launch.

   Without a runner for the exact target, the driver evaluates the
   `cfg(...)` keys as Cargo does. In managed mode the build script runs
   `rustc --print=cfg` with the compiler, wrappers, target and rustflags
   Cargo gave it, from Cargo's invocation directory, and leaves the output
   in `OUT_DIR`. The saved state keeps those values, so a repeat evaluates
   the conditions without starting Cargo. Like Cargo, it does not notice a
   change to the contents of a rustflags argument file (`@file`) alone.
   `CARGO_CFG_*` would not do: it lacks `debug_assertions` in a
   release build, where Cargo still matches it for a runner. A condition
   that does not match or is malformed has no effect. If two different
   conditions with runners match, the driver stops, as Cargo does. It also
   stops at a `cfg(...)` runner if it has no values: when the selection
   builds no managed crate, or when Cargo kept the build script output of an
   older andlang-build, which `cargo clean` removes.

   On macOS and Linux, `run` without a runner becomes the program by
   `exec`, as plain `cargo run` does. The program keeps the driver's
   process id, receives every signal sent to it once, and its exit code or
   signal is what the caller sees. A parent could not pass signals on
   reliably: it cannot tell whether one went to the whole process group
   and reached the program too.

   Nothing is left to remove the manifest and private links when such a
   program ends. On macOS and Linux, every program, harness and runner
   inherits a lock on its manifest, and so do the processes it starts. The
   next managed command removes the files of every manifest that nobody has
   locked, and keeps the others. So does `clean`, which then leaves `runs/`
   in place and removes the rest. If `clean` cannot read `runs/`, it stops
   and removes nothing.

   The driver unlocks its other locks just before `exec`, so a process that
   a build script left running does not hold up the next command. A managed
   build that starts in that moment can replace the program before it runs.

   With a runner, and for `test`, the driver stays the parent. `run`
   passes a `SIGTERM` on to the runner and ends by the signal that ended
   it, without a core file of its own. If a signal ends a test harness,
   `test` names the signal and returns 101. A `SIGTERM` sent to `test`
   ends the driver and leaves the harness running, as under Cargo. Exit
   codes such as 134 stay distinct from signals.

   Each program or test harness gets `CARGO_MANIFEST_DIR`,
   `CARGO_MANIFEST_PATH` and the `CARGO_PKG_*` values of its own package.
   The driver takes them from Cargo metadata and saves them with the
   executable so a repeat can skip Cargo. They replace values from the
   calling process and Cargo's `[env]` table. If the package has no
   description, for example, `CARGO_PKG_DESCRIPTION` is empty even when
   the caller has one. If the metadata after the build gives different
   values, the driver refuses to publish or launch.

   The caller's `CARGO*` variables still count as build inputs. For
   example, if a build script prints
   `cargo:rerun-if-env-changed=CARGO_PKG_DESCRIPTION`,
   changing the caller's description makes Cargo run the script again.
   The launched program still gets its own package's description.

   A program or harness gets the `rustc-env` values its own build script
   printed. The driver matches the package ID and the script run recorded
   in the executable's dependencies. It saves the values with that
   executable, so a repeat can skip Cargo. The last setting of a name wins,
   even over a forced `[env]` entry. A script cannot replace the package
   variables or the private `ANDLANG_LAUNCH_MANIFEST` this way. Cargo
   itself starts the doc tests and would let the script replace the
   manifest there, so the driver refuses such a script in a package
   whose doc tests it is about to run.

   On macOS and Linux the driver gives each program and test harness a
   library search path. It takes `rustc-link-search` directories under
   the target profile from Cargo's report, then adds the profile itself,
   the dependency directories and the Rust toolchain libraries. It asks
   rustc for the library directory and sysroot once per distinct target
   on a build, never on a skip. Host tools use the host libraries.
   The driver queries `RUSTC`, `CARGO_BUILD_RUSTC`, `build.rustc` or
   `rustc` on `PATH`, in that order. It does not replay compiler wrappers
   or flags that change the sysroot. If a wrapper selects another toolchain,
   set `RUSTC` to the compiler that reports that toolchain's paths.

   With a separate build directory, Cargo still filters native searches
   against the target profile. Put native libraries there or supply the
   directory in the caller's path.

   The saved directories precede the caller's current
   `DYLD_FALLBACK_LIBRARY_PATH` or `LD_LIBRARY_PATH`. Without a caller
   path, macOS also searches `$HOME/lib`, `/usr/local/lib` and `/usr/lib`.
   A package's `rustc-env` directive can replace the resulting value.

   Plain Cargo does not take the driver's locks. The driver therefore checks
   that every executable of the build is still the file the build left, by
   its inode, size, modification time and change time. It does so before
   publishing and before each start. When it stays the parent, it also does
   so right after the start. If a file was replaced by then, it kills the
   program it just started and exits with status 2. The replacement can run
   for a moment before that. When `run` becomes the program, nothing can
   check after the start, so a file replaced between the last check and
   `exec` runs, as it would under plain Cargo. Starting a
   private copy would close that gap, but a program can look up its own path
   and find other files from there, so the driver starts the file Cargo
   made. A build that runs at the same time as the driver therefore needs a
   target and a build directory of its own. After a test harness or runner
   exits, the driver checks again. A result from replaced files does not
   count. A runner must wait for the program it starts. If a signal kills
   the runner or the driver cannot verify its start or wait for it, a
   surviving child may still need the manifest and private links.
   The driver leaves them in `runs/`. On Unix it closes its lock files
   without unlocking the child's copies. Windows locks end with the
   driver, so a surviving child has no such protection there.

## Several libraries

A program may name several libraries. Each is its own provider, with its
own copy of the Andlang runtime, and one launch manifest selects them all.
A provider's only visible symbols are its `@export` functions and
`andlang_interface_ID`, named after its interface ID, on macOS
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

The driver gives every program and harness a private manifest. It also gives
a private manifest to Cargo while it runs doc tests, so examples that load
managed libraries use the same providers. On macOS and Linux Cargo inherits
the driver's locks for the duration of the doc-test command. On Windows it
inherits the open manifest instead. Cargo applies its own `[env]`
configuration and target runner to doc-test executables.

```
andlang-launch 1
library geom 3f2a...(interface ID) 9c41...(provider SHA-256) /abs/path/andlang_geom-9c41....dylib
```

## The loader

On the first call into a managed library, the façade:

1. reads the manifest that `ANDLANG_LAUNCH_MANIFEST` names, and refuses
   it unless its first line is `andlang-launch 1`;
2. finds its library's line, and refuses it unless it is the only one for
   that library and its interface ID is the one compiled into the crate;
3. reads the provider file and refuses it unless its SHA-256 is the one in
   the manifest. A file this read finds changed is never passed to
   `dlopen`, so none of its initializers run;
4. opens it with `dlopen(RTLD_NOW | RTLD_LOCAL)`, or on Windows with
   `LoadLibraryW`, refuses it unless it exports `andlang_interface_ID` for
   the crate's interface ID, resolves every export with `dlsym` or
   `GetProcAddress`, and refuses the library if one is missing. The
   library's initializers have run by then, but none of its functions;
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
its own to it, so only another program writing there can do that. Loading
a private copy would not stop a program that can write there, and it costs
time on every start: on macOS, in new processes, the median load took
0.3 ms for the same file and 623 ms for a fresh copy.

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
  The next run removes the files of the ended ones.
- **Stale and wrong manifests:** a provider whose bytes do not match,
  another interface, another protocol and no manifest each stop the
  program with their own message. Section 164 gives a program a library of
  another interface under the program's own interface ID, and a manifest
  with two lines for one library. Both are refused.
- **Interrupted publication:** the driver is sent a kill at six points
  spread across a run after an edit, and each must end it. If the driver
  finishes first, the edit is undone and tried again with a shorter wait.
  After each kill, `current.launch` is the old selection or the new one,
  whole, and names a provider whose bytes match its digest, and the next
  run shows the edit. Section 90 kills it at two known points: with Cargo
  done and nothing published, and with the program started. The first
  leaves the old selection and the second the new one. The driver has
  become the program by then, so the second kill ends the program, and the
  next run removes its files.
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
  run does not launch the static program. It names the packages plain Cargo
  compiled, and builds the program again once they are cleaned.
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

Section 30c counts one runner call for a program and two for a pair of
harnesses, checks the arguments on a build and a repeat, then removes the
runner and checks that the driver does not launch the program directly.
Section 30d compares `cfg(...)` runners with plain Cargo: nested, unmatched
and malformed conditions, two matches, an exact target beside a match, a
cfg set by rustflags and then removed, and one from a relative `@file`.
Without the saved values, only a `cfg(...)` runner stops the run.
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
those fixes, each fails at least one check. In section 90 (described
above) that is only the check that the second kill ends the program; the
rest guards what already worked. The others check these:

- 81: a driver is killed while the script it runs as Cargo is still open.
  The next driver waits for that script at each of the three locks
  (`.andlang-build.lock`, `.cargo-export.lock` and `.andlang-launch.lock`),
  then runs its own build. If that Cargo keeps a library the first one
  built, the run is refused for want of a note, and succeeds after the
  `cargo clean` it names. The section repeats this with the driver's
  standard input closed, and at the first lock with its standard output
  closed. Section 102 kills a driver at the first lock with a build script
  still running.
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
- 86: `andlang cargo test` runs doc tests for a library without a harness,
  skips them when `doctest = false`, and skips Cargo's build on a warm
  repeat.
- 86a: managed tests match plain Cargo's doc-test results, statuses and
  runner calls, including a workspace selection of two doc-test packages.
  If a harness changes the library before the doc tests, the next managed
  run refuses until `cargo clean -p`. An `[env]` entry for
  `ANDLANG_LAUNCH_MANIFEST`, forced or not, does not reach the doc tests.
- 87: the program gets the same `[env]` values as under `cargo run`, in a
  run that starts Cargo and in one that skips it. It is refused when a
  configuration has an `include`, which the driver does not read, or cannot
  be parsed. The last launch manifest stays as it was.
- 87a: a program and two workspace harnesses read their package values
  at run time, even when the caller supplied other values. The second
  managed launch uses no Rust tools.
- 87d: a program and harness call local Rust and native shared libraries
  under plain and managed Cargo on macOS and Linux, including a repeat
  that starts no Rust tools in managed mode.
- 87b: a program and two workspace harnesses read their build scripts'
  values at runtime under plain and managed Cargo. The repeat starts no
  Rust tools, and a variable set by one script stays local to its package.
- 87c: compare the wait status of a program and a test harness that abort
  or exit with 134 under plain and managed Cargo, on a build and a repeat.
- 87e: send `SIGHUP`, `SIGINT`, `SIGQUIT`, `SIGUSR1` and `SIGTERM` to
  plain Cargo and to the driver while a program runs, and `SIGTERM` while
  a harness runs. Compare the wait status and whether the program is still
  running. A program that counts `SIGINT` receives one, whether it was
  sent to the process or to its group.
- 87f: end a program and a harness by `SIGINT`, `SIGKILL`, `SIGTERM` and a
  bad memory access. Compare the wait status with plain Cargo, cold and
  warm.
- 87g: a program, and a copy that outlives it, load their library after
  another managed run. Once they have ended, the next run removes their
  files. `clean` keeps the files of a running program and removes them once
  it has ended. A process that a build script left running does not hold up
  the next run.
- 87h: a copy that outlives its test harness, and a program that outlives
  its runner, load their library after another managed command of the same
  kind, which does not wait for them. Once they have ended, the next such
  command leaves no files of theirs.
- 87i: a signal ends the doc-test Cargo while an example runs. The example
  loads its library, and no other managed command starts until it ends.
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
  script each time, and then runs its own build as in section 81.
- 103: a package with two binaries needs `--bin` or `default-run`. Check
  warm reuse, an explicit override, a changed default and a default whose
  required feature is off.
- 104: a workspace member glob, or a build script that names no inputs,
  sends every run to Cargo. A source edited and given an old modification
  time is still refused.
- 105: `cargo metadata` fails, always or only after the build. Nothing is
  launched. If it fails only with `--offline`, the program runs.
- 105a: plain and managed `run` and `test` return 101 for a Rust compile
  error, both on the first build and after a successful launch. Neither
  starts the old executable.
- 106: `clean` runs while a crate is verified. It waits, and so does a
  second package command. With nothing running it leaves no `target`.
- 107: none of the files a program has open is one of the driver's locks,
  after a build or without one. As a control, the program opens each lock
  above descriptor 255 and a child that inherits it reports it.

Sections 119 to 123 and 130 to 132 cover a fourth:

- 119: a procedural macro prints while Cargo reports. Its text is shown and
  the program runs.
- 120: a build script writes a file it watches, by name, through a watched
  directory or through the package watch. The run in which the file appears
  starts nothing, and the next two start the program. The same holds for a
  script that read no file and then made it, or that changed the permissions
  of what it read, once that file is touched. A source edited after it was
  compiled is still refused.
- 121: the `target` directories of two libraries are links to one directory.
  The driver takes that lock once and does not wait for itself.
- 122: a run is refused, or its driver is killed while Cargo goes on. Another
  checkout with the same target directory is refused. After the kill the
  first one is refused too, until it cleans the package. What plain Cargo
  builds in the other checkout after a rejected report is not taken for the
  first one's.
- 123: a file included through `..` is an input. An edit with an old
  modification time is refused. If the path goes through a link, every run
  goes to Cargo.
- 130: a program with a Git dependency starts without Cargo, also after a
  private Andlang edit. A new locked revision is built.
- 131: a file inside a watched directory is edited and given an old
  modification time. The run is refused until the file is touched. That
  also holds below `.git`, and below `target` beside a `Cargo.toml`.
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
  The other checkout is refused, naming the packages to clean, and then runs
  its own program. After a plain build in a checkout's own directory, the
  driver still accepts the local packages it had built there itself.
- 150: a file the driver has to compare across the build cannot be read.
  Cargo is not started and nothing is launched. When the state file cannot
  be written, nothing is launched and the last launch manifest stays. The
  same holds when Cargo keeps a unit whose dep-info is gone.
- 158: the debug state is copied over the release one. The release run asks
  Cargo and starts the release program. The state of one binary copied over
  that of another does not start the wrong one. Then the line that names a
  variable is deleted from a program's dep-info. Cargo keeps the program,
  and the driver refuses it each time and names the package to clean. A run
  with another value of the variable rebuilds it. A release run is refused
  the same way, and the command it gives cleans the release build. A data
  file deleted from the dep-info and edited with an old modification time is
  refused too. A `cdylib` that plain Cargo built again is refused, naming
  the package to clean.
- 159: plain Cargo builds a test harness, and another file takes its place
  before the driver first sees it. The harness is not started. Cargo's report
  leaves out a dev-dependency or a program that an integration test starts,
  or exchanges the roles of a program and its harness. Nothing is started.
  The note of who built a unit cannot be read, and the unit is refused. A
  link takes the place of a file a build script wrote, and the old program is
  not started. A pipe in place of a source or of the launch lock does not
  block the driver. `--bin` with a pattern that selects one program runs it,
  and `test --lib` tests a library that has `test = false`.

  A program, harness or library that is not as its build left it is refused.
  For the harness that also holds after its end marker is touched, and for
  the library when Cargo links it into a new program. A program whose note
  is gone is refused each time.

  Another source directory is moved into place with its old times. A second
  selection of the same unit is refused until the source is touched, and
  runs if the first directory is moved back. A unit whose source record is
  damaged is refused until the source is touched. The next run is then
  skipped.

  The start time in an ownership note is changed, or a failed build reports
  nothing. The other checkout is refused both times.

  Cargo's report names a variant of the program that Cargo did not select,
  or leaves out one of two programs that a pattern selects, or the manifest
  path of a member's test. Nothing is started. The same holds if it leaves out
  the library of a program with `required-features`. After such a report the
  library has no note, so a whole report is refused too, until the package is
  cleaned.

  Two dependencies name different versions of the same package. Only the
  version named by the feature requirement enables the second binary. If
  the report omits its test harness when enabled, neither harness starts.
  A workspace member that requests a feature of another member enables
  its harness only when both members are selected.

  `-p` runs a dependency outside the workspace. Two locks that are one file
  are refused, and so is a pipe in place of `andlang-managed.toml`, before
  the build or after it.
- 160: a build script reads the permissions of a file it watches. After they
  change and the file is touched, the script runs again and the program
  prints the new value. The run after that is skipped. A pipe in place of a
  provider or a generated source is replaced and the program runs. A pipe in
  place of `Cargo.toml` is refused, and so is one in place of `main.rs` or
  of a module, before the first build and after it. None of them blocks the
  driver. `test` builds an ordinary example beside the harnesses and does
  not start it. The repeat is skipped, and a missing example is built again.
  A report that leaves the example out starts no test. A pipe in place of a
  bench with `test = true` or of one of Cargo's fingerprints is refused, and
  so is a lock file of Cargo's with two names. The same holds for a pipe in
  place of the program's dep-info, or of the workspace manifest above a
  package that the program names by path. A pipe in place of a module
  behind a linked source directory is refused before the build. A file that
  a build script without `rerun-if` lines read is removed. The program with
  the old value does not start, and after a `touch` of `Cargo.toml` the
  script runs again.
- 161: a unit's owner note is removed, its dep-info loses a variable before
  Cargo's report ends, or a script takes the place of the program. Nothing
  is started until the package is cleaned. The same holds for a program
  linked with an older copy of a library, also after the right copy is back,
  and for units that a failed build left without the end of its report. It
  also holds for a program linked with a replaced library of a vendored
  crate, and for one compiled while the saved output of its build script was
  altered, also after that output is put back. A `cargo` that adds a feature
  starts nothing.

  A file outside the package disappears after rustc read it. Neither a new
  build nor a kept one starts. A generated file changes after rustc read it.
  The program is refused, and the next run builds it again. The saved
  output of a build script loses its `rerun-if-env-changed` line and keeps
  its time. Nothing is started, and Cargo then runs the script again. A
  damaged run record is named before the build, and the full clean it asks
  for is enough.

  The library is edited while Cargo runs. The program starts with the
  provider built before the edit, and the next run uses the edit.
- 162: a program in place of `cargo` passes on a true report of another
  build: with another value of a variable, without the default features, or
  of another package than the URL given to `-p`. Nothing is started, the
  first time or the second. The URL works with Cargo itself. `cargo test -p`
  tests a dependency whose default features are turned off, and the same
  package as a workspace member only with them. A pipe in place
  of `.rustc_info.json` is refused, and so is one in place of a manifest
  that a manifest with arrays of tables, floats and dates names. A build
  script reads through a link in a directory it watches. An edit there with
  an old modification time is refused, and after a `touch` the new value
  runs. A script that changes a watched file outside the package starts
  nothing, and the next run uses the new contents. One that writes and
  watches a file in its `OUT_DIR` runs every time. If it reads the file
  first and backdates the replacement, the first run and both ordinary
  and forced retries start nothing until a `touch`. The script of a vendored
  package watches a file in the program's package, and then one outside
  every package. A new time asks Cargo, an edit with an old time is refused
  each time, and after a `touch` the new value runs. A program in place of
  `cargo` that names other output directories with each answer is refused
  after a few of them. The `cargo clean` command names a package that is
  called `CARGOtrial`, like one of Cargo's variables.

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
  tracked, and a change to it does not rebuild. The same holds for a file
  that a build script reads without naming it, if Cargo's implicit package
  watch does not cover it. That watch leaves out what `[package] exclude`
  lists and everything outside the package. The driver's wider inventory
  can stop a launch but cannot make Cargo rebuild. The script has to name
  such a file with `rerun-if-changed`.
- The program must depend on the crate at the path `package --for cargo`
  uses. A crate taken from a registry cannot be switched to managed mode
  without a `[patch]`.
- Provider files in `target/andl/managed/providers` are pruned to the
  current selection and the seven newest others. Pruning leaves private
  links alone, including those for libraries not yet loaded. On macOS and
  Linux, the files of an ended `run` stay in `runs/` until the next managed
  command or `clean`. On Windows this happens only if the driver was killed
  or a process outlived the program.
- A process that outlives its program, harness or runner and has closed the
  descriptors or handles it inherited, or was started without them, no
  longer keeps its manifest in use. Its
  files are then removed, even if it has not loaded its library.
- A signal sent only to the driver leaves the program running on Windows,
  for `test`, and with a runner, except a `SIGTERM` to `run` with a runner.
- The driver trusts a state file that names the same program directory and
  selection and whose SHA-256 matches its contents. An older one put back
  whole is accepted.
- A local unit that the driver did not see Cargo compile is refused, even
  when nothing is wrong with it. That is so if plain Cargo built it, if a
  driver from before these notes did, if the driver was killed before it
  wrote the note, or if the note was deleted or not copied with the build
  directory. The message gives the `cargo clean` command. For a registry or
  Git unit the driver compares the dep-info with Cargo's copy instead. If
  the same variable was removed from both and the copy's time was put back,
  the variable goes untracked until the next build of the unit, and a skip
  can then be stale.
- For an unhashed legacy-layout artifact, an old ownership note may use the
  dep-info mtime instead of the invocation time.
  The driver accepts it only when that time is at least the compilation time
  and no later than the current dep-info mtime, so touching the dep-info does
  not erase a valid foreign owner. New notes and source freshness use the
  invocation time, not the dep-info mtime.
- Plain Cargo does not take the driver's locks. It writes a unit's start
  time before it compiles and the dep-info after. If it compiles a unit
  while the driver writes the notes, the note can pair the new start time
  with the old dep-info. The next run then refuses the unit until it is
  cleaned as the message says. A competing promotion can escape the
  report-time check if the filesystem cannot distinguish the timestamps or a
  wrapper delays the report. If it replaces a program after the last check
  before a start, the other program can run until the driver stops it, and a
  harness can start a replaced program by its path. The driver then reports
  an error, but cannot undo what that program did. Give concurrent builds
  separate target and build directories.
- The driver takes from Cargo's report which unit Cargo chose for the
  request. It checks the unit's package, target, directory, features and
  dependencies, but not each profile setting. It can tell that a program of a
  workspace member lacks a default feature, but not that a library, or the
  harness of a dependency outside the workspace, lacks a feature it should
  have. `cargo metadata` lists the features that all workspace members turn
  on together, so a program in place of `cargo` can also add one that only
  another member asks for. If a program in place of `cargo` answers with the
  complete report of an earlier build that had other settings for the same
  profile, the driver starts that earlier build.
- Each check of a build reads Cargo's report, `cargo metadata` and the
  unit's records again, so there is no single description of a unit that all
  of them use. The notes that admit a kept unit are written only after every
  unit of the report was looked at. The source records are written after
  those, also when the run is then refused, and do not admit a local unit by
  themselves. The driver looks for some fields of Cargo's fingerprints in
  their text, since its JSON reader would round 64-bit numbers. A
  fingerprint spelled in another way is refused.
- The driver does not look for Cargo's own fingerprints before a skip. If
  one is deleted, plain Cargo compiles the unit again, while the driver goes
  on using the program it has. Its inputs are unchanged. `--cargo` asks
  Cargo.
- The tests of damaged reports, replaced programs and killed drivers run on
  macOS and Linux. The Windows edit loop also tests a relative environment
  setting, the read-only attribute and a change between two old file times.
  Another Windows step compares doc tests and `cfg(...)` runners with plain
  Cargo, and a third checks processes that outlive a program, a harness or
  a doc test.
  The GNU and MSVC tests copy debug state over release state and remove
  an environment variable from dep-info with a check-only unit beside
  the program.
- `andlang cargo` takes only the options listed under "Commands". It has no
  option for features, a profile, a target, a manifest path or a test name,
  so a binary whose `required-features` are not on by default cannot run in
  managed mode.
- A plain `cargo check` can run a build script again, and the driver then
  has no record of what the script read. If only the permissions of a
  watched file change after that, its change time is newer than the script's
  start. The driver cannot tell that from an edit and refuses to launch. The
  message names the file, and `touch` on it clears the refusal.
- The source files of a registry or Git dependency are taken as fixed by
  `Cargo.lock`. An edit made by hand inside Cargo's own copy is not noticed.
  What Cargo built from them is checked like any other unit.
- Every file of the local packages is hashed on each run. That is cheap for
  a small program. A large workspace would want modification times first.
