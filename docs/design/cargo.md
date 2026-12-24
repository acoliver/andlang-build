# Rust dependencies built by Cargo

Status: first version, for acoliver/andlang#21. Local Cargo packages and
packages named from crates.io, any number per program, on the host target. The code is `pkgs/build/src/cargo.and`, and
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
`features = [...]` is passed to Cargo. The compiler also accepts
`import = [...]`, which selects declarations projected from the crate
(D025). Nothing projects them yet, so the build tool refuses an entry with
`import`, saying to declare the functions with `extern "C"` instead. It
also refuses any key it does not read, so a key cannot be accepted and
then do nothing (`tests/cargo` section 11). `tree` lists the package marked
`[cargo]`, and `metadata` lists it under `providers`. `tree -i ALIAS`
shows what imports it and what depends on those packages, and `why ALIAS`
lists the paths to it. Both name it by its alias and identify it by its
directory, so one Cargo package imported under two aliases is found by
either, with the other alias shown on its edge. Neither starts a Rust
tool.

## The cargo action

The build gains one action, between `emit-c` and the C compiles:

```
emit-c -> cargo -> cc-compile (each unit) -> link
```

`cargo` runs `cargo rustc --lib --locked --crate-type staticlib` in the
package directory. Its outputs are the archive, the list of native
libraries rustc says a link with it needs, and rustc's warnings as it
rendered them. The link takes the archive after the program's objects, then
those libraries.

The warnings are printed after the step, on a successful build as on a
failed one. They are stored with the library, so a build that reuses it
prints them again without starting Cargo, as `check` does with the
compiler's warnings. Cargo's own warnings about its manifest are not shown.

It comes after `emit-c` so that an error in the Andlang code is reported
before a Rust build starts.

Only a program that reaches a provider has a `cargo` action. A program
with no provider starts no Rust tool (`tests/cargo` section 12). Neither
does a native member of a workspace whose other member uses Rust, so it
builds with no `cargo` or `rustc` installed. Its actions are keyed on its
own graph, not on the workspace's members or its `andlang.lock`. Built in
a workspace without the Rust member, it has the same three keys and takes
the same results (section 12b).

## What the action is keyed on

Like the other actions, the key holds what the tool reads and no paths.

| Input | How it enters the key |
|---|---|
| The Rust toolchain | What `cargo -vV` and `rustc -vV` report |
| Profile | Debug or release, and the Cargo features |
| The package | Every file in its directory, by content, except `target` and `.git`. This includes `Cargo.lock`, which pins registry crates by checksum |
| Cargo settings | Config files in the directories above the package and in Cargo's home |
| A workspace above | Any `Cargo.toml` in the directories above, since Cargo looks upward for a workspace |
| The C tools' environment | The variables of `toolchain.CC_KEYED` that are set, such as `MACOSX_DEPLOYMENT_TARGET`, `SDKROOT` and `CPATH` (build-v0.md) |

Cargo runs with a cleared environment. Only `PATH`, the tools' home
directories, `RUSTUP_TOOLCHAIN`, proxy and certificate settings and `TMPDIR`
pass through, plus `CARGO_INCREMENTAL=0`. So `RUSTFLAGS` or a `CARGO_*`
variable in the caller's shell cannot change the result.

The variables that change the C tools' output pass through too, since they
change rustc's and build scripts' output the same way: rustc reads
`MACOSX_DEPLOYMENT_TARGET`, and the `cc` crate reads the SDK and `CPATH`.
Each one set is in the key, and Cargo gets a target directory of its own
for each such set of values. Cargo decides what is fresh from its own
records, which leave these out, so in one shared directory it reused
objects built for macOS 11.0 under a key that said 12.0. `tests/cargo`
section 11g checks both on macOS.

Cargo also judges its own sources by modification time. An edit that
leaves an old time, as unpacking an archive or restoring a backup can,
gives a new key, but Cargo would keep the library it made from the earlier
contents, and the driver would store that under the new key. So the area
records which contents each package directory was last built from. When
they differ, or there is no record, the driver runs `cargo clean -p` for
the package and its path dependencies before the build. Registry crates
stay compiled. Packages built together need no record, since each copy's
directory is named by its contents. `tests/cargo` section 6b checks this.

For a single package, rustc records the package directory as `.`. On
Windows it also records the path of each object in the archive, including
objects from dependencies. The driver maps the shared target directory to
`/andlang-target` for every crate. It passes the options through
`CARGO_ENCODED_RUSTFLAGS`, separated by ASCII 31, so spaces in a store
name stay part of the path.

For an ordinary single package with `build.rustflags` or target-specific
flags in Cargo config, environment flags would replace Cargo's choice.
The driver leaves Cargo in charge and the archive may still name the
store. `tests/cargo` section 7 compares the library bytes from two stores
for the default configuration.

Before computing a review digest or looking up a library, the driver
checks each config file Cargo would read. Where both names exist, Cargo
reads `config` and ignores `config.toml`. The driver refuses a top-level
`include` even if the named file is in the package. An included file can
in turn read settings outside the tracked files. Changing just one such
setting left a warm build printing `commas: 3` while a clean build printed
`commas: 13`. Put the settings directly in the active config file instead.

## Identifying the tools on a cache hit

A stored result is used without running Cargo or rustc at all. That needs
the toolchain's identity without asking the toolchain, so the answer is
remembered in the store, as the compiler's digest already is.

- **What names the memory:** the package directory, the `cargo` and `rustc`
  found on `PATH`, rustup's settings file, `RUSTUP_TOOLCHAIN`, and any
  `rust-toolchain` file at or above the package. These decide which
  toolchain rustup selects. Cargo's and rustup's homes are found as they
  find them: `CARGO_HOME` and `RUSTUP_HOME`, else `.cargo` and `.rustup`
  in the user's home, which is `USERPROFILE` on Windows. Windows does not
  normally set `HOME`, and with only `HOME` looked at, `rustup default`
  switching the toolchain there went unnoticed. Cargo's home
  configuration was not tracked either, and the ledger counted 0 bytes of
  registry crates.
- **What validates it:** the device, inode, size, modification time and
  change time of the real `rustc` and `cargo` binaries in the selected
  toolchain. The files on `PATH` and rustup's settings file are compared
  the same way, not by content. The change time shows an edit that keeps
  the size and puts the modification time back.
- **When the tools are asked again:** whenever Cargo is about to run. If
  the answer differs from the remembered one, the key is recomputed first.

rustup can select a toolchain per directory, so the first build in a new
checkout asks once (three short commands) and builds nothing.

`tests/cargo` puts logging wrappers for `cargo` and `rustc` first on `PATH`
and asserts the log is empty after a no-change build and after a private
Andlang edit. Section 147 changes rustup's default toolchain in a settings
file of the same length, puts its modification time back, and expects the
tools to be asked again. Section 148 names the tools through a relative
`PATH` entry. Only those found from the directory the build was started in
may run, not others at the same relative path in the Rust package.

## Reuse after reviewing host code

For a single local Cargo provider, a developer or CI owner can approve reuse across
Andlang edits and checkouts. It is for a fixed Rust dependency graph:
the digest covers the provider's own Rust sources, so any Rust edit in
the provider expires the approval, and builds use ordinary policy until
the new digest is reviewed. This requires reviewing the build scripts,
proc macros and their transitive dependencies. Leave approval unset for
code whose inputs you cannot account for. The default policy below then
delegates freshness to Cargo.

Programs with multiple providers or a provider named directly from the
registry always use ordinary policy. Requesting a digest with `show`
stops those builds before Cargo runs.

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
and ancestor manifests, profile, requested features, keyed C tool environment
and declared input names. A mismatch reports the new digest and uses ordinary policy.
The archive key also covers the Rust toolchain identity, the contents of
the declared files and hashes of the environment passed to Cargo. That
environment includes `PATH` and `HOME`, since build scripts can search
`PATH`, so two shells with different values do not share a reviewed
result. A data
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
and link metadata, then discards the temporary target. The temporary
directory is mapped to `/andlang-build` with `--remap-path-prefix`. On
Windows rustc writes the target directory into a static library, as the
path of each object it holds, so without the mapping every reviewed
library named a directory that no longer existed and differed between
builds. The scan for build directories then refused to keep it, and a
reviewed proc macro was never reused on Windows. Concurrent callers
share the existing per-key producer lock. A stored result, whether found
at once or after waiting for that lock, is the one for the inputs as they
were hashed, as for every other action; an edit made since is seen by the
next build.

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
then decide what it redoes, as in a plain `cargo build`. The build reports the scripts and macros Cargo identified, and what the fallback
cost that build: the time spent in Cargo and the CPU it used, as in
`note: ... This build spent 0.183s in Cargo, 0.410s of CPU`. If either is
present, the driver skips the extra archive read and checkout-path scan.
It still hashes the archive for linking. For a graph without host code,
the path scan remains necessary before sharing a result.

| Case | Why |
|---|---|
| A build script anywhere in the Cargo graph | It is host code that can read any file or variable |
| A proc macro anywhere in the graph | The same |
| A library that contains its own package directory, as `env!("CARGO_MANIFEST_DIR")` puts it there | Another checkout would be handed this one's path |
| A crate that reads a variable Cargo is passed but the key does not hold, as `env!("HOME")` does | A build with another value would be handed this one's |

The scan looks for the directory as Cargo spells it. On Windows that is
with backslashes (`D:\a\app\rust\glue`), where andlang-build holds
`D:/a/app/rust/glue`. Looking only for the second, the scan missed every
such library on Windows, and the result was stored and reused. The Windows
job's step "What a Rust package reads that the key cannot cover" checks
it, with a file read from outside the package, a source under its
`target`, a workspace above it, and a build script.

For one local provider, the driver compares tracked package files before and after Cargo runs,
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
- **A registry package without a `version`.** Refused, naming what is
  needed.
- **Another target.** The program is built for this machine, so its Rust
  library must be too. If the nearest Cargo configuration that sets
  `build.target`, in or above the package or in Cargo's home, names any
  other target, the build fails before Cargo runs, naming the file, the
  target and the host. Only a file can set it, because Cargo runs without
  `CARGO_BUILD_TARGET`. Naming the host is accepted. Before this check, a
  target whose standard library was installed built a library that the
  link rejected with "found architecture 'x86_64', required architecture
  'arm64'".
- **A function defined twice.** If a function the program calls through
  `extern "C"` is defined by more than one member of the Rust library, for
  example by two crates in the Cargo graph that export one name, the build
  fails and names both members. This applies to every build, stored or not.
  Cargo and the linker accept the library, and the linker would take
  whichever member it finds first. The build reads only the archive's symbol
  index (BSD on macOS, GNU on Linux) and the program's emitted C, where the
  compiler declares each foreign function with `AND_SYM("name")`. Only
  called functions are checked, because weak definitions, such as inline C
  compiled into several objects, are legitimately duplicated.
- **An Andlang package carried by the Rust library.** A crate that
  `package --for cargo` made links `andlang_NAME` from its build script,
  which Cargo reports. If the Rust library carries such a crate and NAME is
  a package of this program, the build fails before linking, naming the
  package and the crate, and says whether it is a cycle (the package, or
  one it depends on, declares the Rust provider) or a second copy. The
  crate is a snapshot of the package from when it was made, and which copy
  a call reaches would depend on the link order. The fix is to drop the
  crate and declare the package's exports in an `extern "C"` block in
  Rust. The cargo result records what it carries (`andlang-libs`), so a
  stored result is checked too. acoliver/andlang#21 asks for dependency
  cycles and duplicated link inputs to be detected explicitly; a cycle
  through crates.io is Cargo's own to refuse.

`tests/cargo` has a check for each. `tests/cargo/controls.sh` removes
30 safeguards one at a time and reruns the checks. Each removal should
make at least one check fail.

## Several Cargo packages in one program

A program whose packages depend on more than one Cargo package gets one
static library holding all of them. Two libraries would each carry Rust's
standard library and collide at link time. Built together, the program has
one copy of the standard library, and each registry crate is compiled once.
A single Cargo package is built in place, as above.

On a miss the build:

1. **Copies each package** into the Cargo scratch area, under a directory
   named by the digest of its features and files. An unchanged package keeps
   its directory, so Cargo reuses what it compiled from it. Every file is
   hashed again as it is copied and must match the key, so an edit during
   the build fails it.
2. **Writes a package `andlang-providers`** in the parent of the copies,
   with a relative path dependency on each. Cargo uses paths relative to
   the workspace root for crate identities under it. When the copies were
   siblings of the generated package, the store path changed the symbol
   names even after rustc had removed the path itself. `workspace.exclude`
   keeps the copies as dependencies, so their development dependencies do
   not enter the program's lock.
3. **Seeds its `Cargo.lock`** with every `[[package]]` entry of the
   packages' own locks, then lets Cargo resolve from that. If any registry
   crate a package locked is not in the result, the build fails and names
   it: the program would otherwise link a version its package never locked.
   Locks that pin different versions of one semver-compatible crate cannot
   both be kept, so they must be brought to the same version.
4. **Builds it** with `--remap-path-prefix=<scratch>/src=/andlang-src`
   for every crate, alongside the target directory mapping on Windows.
   Before storing the library, the driver checks it for the source path.
   Section 11c compares two cold builds in different stores, one with a
   space in its name, as well as a hit in a shared store.

The driver hashes the toolchain, the profile, the active config in Cargo's
home and each package's digest, in digest order. This includes the home
config even when every crate comes from a registry. The result does not
depend on where the packages are or which alias names them. Two aliases
for byte-identical packages are one crate.

Section 11d of `tests/cargo` builds `memchr` without a local Rust package.
It keeps the project, store and `CARGO_HOME` fixed and changes only
`profile.dev.opt-level` in the home configuration from 1 to 2. Cargo
builds a different archive. Restoring 1 reuses the original action and
archive without running `cargo rustc`.

Refused, because Cargo would ignore the setting without a word once the
package is no longer the one it builds: a `[profile]` or `[replace]` section
in one of their manifests. Each message says to move the setting or link
one Cargo package. A Cargo configuration file above the store is refused
too, since it would apply without being part of the key.

A Cargo configuration file is carried over. Cargo reads configuration from
the directory it runs in and those above it, which for packages built
together is the generated package in the store. So the configuration each
package would read alone, besides Cargo's home, is written to the generated
package's `.cargo/config.toml`, and each package gets what it would get
alone. That is only possible when they agree, so these are refused, each
naming the packages and files:

- a package that reads two configuration files, its own and one above it,
  or two above it, since Cargo merges them and only one can be carried
  over;
- two packages reading configurations with different contents, or one
  reading one and another none;
- a setting Cargo reads as a path relative to the file's directory, which
  in the store would name something else: `build.target-dir`,
  `build.dep-info-basedir`, `paths`, `install.root`, a source's
  `directory` or `local-registry`, a patch's `path`, a build script
  override's `rustc-link-search`, an `[env]` entry with `relative = true`,
  and a program (`build.rustc`, `build.rustc-wrapper`, `build.rustdoc`,
  a target's `linker` or `runner`) named with a relative path. A bare
  program name is looked up on PATH, as it would be anyway.

The file is part of each package's key already, as its own file or as a
configuration above it. Its `build.target` and rustflags are checked as a
single package's are. `tests/cargo` section 11m puts one configuration
above `glue` and `extra`, whose `[env]` setting `extra` reads at compile
time, and checks the three refusals.

A `[patch]` section is carried over instead. Cargo takes it only from the
package it builds, so each package's `[patch.SOURCE]` entries are lifted
into the generated package's manifest, and a `path` is rewritten to the
same place in the package's copy. The patch then applies to every package
in the program, as it would in a workspace with the patch at its root, and
a crate a patch replaces is exempt from the rule that every crate a
package locked must survive resolution. Refused:

- a `path` that leaves the package, since the files it names are outside
  the key, as they are for a package built alone;
- two packages patching one crate of one source differently, since the
  program can hold only one, naming both packages.

The patch is in the package's `Cargo.toml`, so it is in the package's
digest and in the key. `tests/cargo` section 11k patches `memchr` with a
stand-in inside `glue` and builds it together with `extra`. The program
shows both packages calling the stand-in, and the two refusals.

`tests/cargo` section 11c covers this case. It builds `glue` and `extra`,
both using `memchr`, into one program and checks its output. A second
checkout is a hit with the same key. A private edit in `extra` rebuilds the
library, adds one copy and keeps `glue`'s, and only that checkout's program
changes; reverting the edit is a hit again. Two locks pinning different
`memchr` versions are refused, as is a `[profile]` section. Two aliases for
identical packages build as one.

## Packages named from crates.io

```toml
[dependencies]
zlib = { provider = "cargo", package = "libz-sys", version = "1", features = ["static"] }
```

A package named from the registry is built like several packages together,
even when it is the only one, since there is no directory to build in. The
generated package depends on it as `r0 = { package = "libz-sys", version =
"1", features = [...] }`. Without projected declarations, Andlang code calls
it through `extern "C"`, so this is for crates that export C functions,
such as `-sys` crates. `tests/cargo` calls zlib's `crc32` this way.

The crates it resolves to are pinned in `andlang.cargo.lock`, beside the
program's `andlang.toml`, in Cargo.lock format, holding only the entries
from a registry. Commit it, as with `andlang.lock`.

- **Written** after Cargo resolves the first time, with `lock wrote`.
- **Seeds the next resolution**, so the program keeps the crates it pinned.
  Cargo may drop an entry or add one, for example when a version
  requirement changes; the file is then rewritten, with `lock updated`.
- **`--locked`** refuses a missing file, and a file Cargo would change.
- **In the key:** the registry packages with their versions and features,
  and the pinned entries, so a build that reuses a stored library is of the
  crates in the file. Without the file there is no key until Cargo has
  resolved.
- **Line ends:** a lock read from a checkout may have CRLF line ends, as
  git's `core.autocrlf` gives on Windows. Carriage returns are dropped
  before the entries are read. Before, such a lock was read as one header
  with no entries, and the second build of a program with a registry crate
  seeded Cargo with `memchr` twice, which it refused.

The local packages' own `Cargo.lock` pins must still all be kept, as
above; a registry package may add crates but not move theirs.

## The dependency ledger

`andlang-build ledger [-p NAME] [--release] [--json]` accounts for the last
build of a program, by part. It reads the build's trace and the store, and
starts no tool, so it works the same whether Cargo ran or the library came
from the store.

```
ledger     d, debug: the last build succeeded
native     emit-c: 1 action, 1 built, 85214 bytes of C, CPU 0.038s
           cc-compile: 1 action, 0 built, 68960 bytes of objects, CPU 0.000s
rust       glue, old: cargo built, a 19348424-byte library, CPU 0.672s
           in the library, local: glue 0.1.0
           in the library, from a registry: libc 0.2.191, memchr 1.0.2, memchr 2.8.4
           host code: build-script libc
           duplicated: memchr (1.0.2, 2.8.4)
           this build: Cargo compiled glue 0.1.0; reused from its working files: libc 0.2.191, build-script libc, memchr 1.0.2, memchr 2.8.4
glue       no projected adapters, as the boundary is hand-written `extern "C"`; generated packages: andlang-providers
link       built: a 1594680-byte program from 68960 bytes of objects and a 19348424-byte Rust library, CPU 0.107s
disk       durable: 21097474 bytes in the store for this build's results, kept until collection evicts them
           transient: 247939072 bytes of Cargo working files in the store, shared by every program; collection removes them first, and Cargo remakes what a build needs
             246013952 bytes in Cargo's target directories
             0 copies of Cargo packages built together, 0 bytes; 0 of them, 0 bytes, are of sources this build did not use
           101302272 bytes in Cargo's home for these registry crates, outside the store's limit
```

- **Rust** lists what is in the library. The cargo action stores this as
  an output, `crates`, one line per unit: kind, name, version and kind of
  source, with no paths. It includes crates that only build scripts use,
  which Cargo's messages do not mark. If the result has been evicted since
  the build, the ledger says the crates are not known.
- **Disk** separates durable bytes from transient ones. The build's
  results stay in the store until collection evicts them. Cargo's working
  files are transient: collection removes them first, and Cargo remakes
  what the next build needs. Within them the ledger shows Cargo's target
  directories, and the copies of local packages built together. A
  package is copied once for each version of its sources, so copies of
  versions no longer built stay until collection; the ledger counts the
  ones this build did not use, from the member digests in its trace.
  `tests/cargo` section 11c checks it after an edit and after reverting
  it. Duplication inside the library, a crate in two versions, is
  durable and listed under Rust.
- **This build** says what Cargo did in the last build: the units it
  compiled, and the units it reused from its working files in the store,
  which Cargo marks `fresh`. Two programs whose Cargo packages share a
  crate compile it once (`tests/cargo` section 11h). This comes from the
  build's trace, not from the stored library, since another run with the
  same key could reuse more or less. When the library came from the store,
  Cargo did not run, and the ledger says so.
- **Duplicated** names each library compiled in more than one version.
- **Glue** is empty until D025 generates adapters. The generated package
  that joins several Cargo packages holds only `extern crate` lines.
- **Disk** counts this build's results once each. It also counts Cargo's
  target directories in the store, and the source and `.crate` files Cargo's
  home holds for the registry crates, which matched `du` on the test
  machine. Cargo's home is outside the store's limit, and the ledger reports
  it so that those bytes are not mistaken for savings.
- **A failed build** is reported with its status and first line, from the
  trace a failed build now writes.

`tests/cargo` section 11f checks the ledger of a hit with no Rust tool
started, `--json`, a real duplicate (`memchr` 1 beside 2), and a failed
build after a successful one. Section 12 checks a program with no Rust
part.

## Cargo's working files

Under ordinary policy Cargo's target directory is a scratch area of the store,
`scratch/cargo-<toolchain>/target`.

- **Shared:** every checkout uses the same one, so a registry crate is
  compiled once for all of them. Cargo's own fingerprints keep checkouts
  apart.
- **One Cargo at a time:** a build takes the area's lock before it takes any
  job slot, so a build waiting for the area holds no slot.
- **Job slots:** Cargo gets `-j N`, where N is the number of slots this
  build could take at that moment. Cargo makes a jobserver of N tokens
  for the compiles it starts, and rustc's code generation threads and
  build scripts using the `cc` crate draw on it too. A build script that
  runs `andlang build` in the same store is lent the first slot
  (`store.md`, "A build inside a build").
- **A parent's jobserver** (under `make -jN`, or a Cargo build script) is
  passed to Cargo in `CARGO_MAKEFLAGS`, and Cargo takes its jobs from it,
  ignoring `-j`. This build runs nothing else while Cargo runs, so Cargo's
  one job without a token is this build's. In `tests/cargo` section 11e,
  with two tokens in a named pipe Cargo compiled `glue` and `extra` at once
  in two builds in a row, so no token was lost. With none it compiled one
  at a time, though the store had free slots. Before this, Cargo got `-j 1`
  under a parent's jobserver.
- **Counted and collected:** `cache status` reports scratch bytes. They
  count toward the store's limit, and collection removes a scratch area in
  its turn among the results, by last use (`store.md`, Eviction). An area
  in use is left alone, so while Cargo runs its target directory (about 40 MB
  for the test fixture) takes its share of the cap and results are evicted
  to make room. A cap not much larger than that leaves room for little
  else.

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

### Incremental compilation and sccache

Cargo runs with `CARGO_INCREMENTAL=0`. Measured on 2026-12-18 (macOS
arm64, load 32 to 45) with a generated local crate of 12 modules of 60
functions using `memchr` 2. It was built as the cargo action builds it,
with `cargo rustc --lib --locked --crate-type staticlib -j 2` in debug
and the package directory remapped to `.`:

| | `CARGO_INCREMENTAL=0` | `CARGO_INCREMENTAL=1` |
|---|---|---|
| Cold build, two runs each | 2.0 s, 2.0 s | 2.3 s, 2.2 s |
| An edit to one function's body, median of 3 | 1.84 s | 0.29 s |
| Target directory after the edits | 159 MB | 227 MB, of which 109 MB is `incremental/` |
| Archive bytes: cold, after three edits and their revert, and a clean build in a second target directory | all three identical | all three different |

Incremental compilation saves about 1.5 s for each Rust edit of a crate
this size. But it gives a different archive for the same source,
depending on what was built before and in which target directory, and
two clean builds of one source differ too. The store holds one result
for each key and shares it between checkouts, on the premise that the
same inputs give the same bytes, which a reproducibility check can
test. So the setting stays.

sccache (0.20.1, `RUSTC_WRAPPER`) gave the same archive bytes as a build
without it. Into a new target directory with its cache warm, the build
took 0.4 s against 2.0 s without it, with a 9 MB cache. Its gain is
where Cargo cannot reuse its own work:
- after collection has removed the Cargo scratch area;
- for a second set of `CC_KEYED` values, which gets a target directory of
  its own.

Within one scratch area Cargo already reuses every registry crate. Cargo
runs with a cleared environment, so a `RUSTC_WRAPPER` in the caller's
shell does not reach it. Passing one through would put a program the
key does not identify between Cargo and rustc. It is not passed until
there is a way to name the wrapper in the key.

## On Windows

A `provider = "cargo"` dependency builds on Windows x64 with Rust's GNU
toolchain (`x86_64-pc-windows-gnu`). Andlang programs there are linked by
MinGW-w64 gcc, which links the GNU target's `.a` static libraries and
not the MSVC target's `.lib`. So when `rustc -vV` names a
`*-windows-msvc` host, the build stops before Cargo runs and says which
toolchain to install and how to select it.

Three things differ from Linux and macOS:

- **The environment Cargo gets** also holds `SystemRoot`, `SystemDrive`,
  `windir`, `USERPROFILE`, `LOCALAPPDATA`, `TEMP` and `TMP`. Without
  `SystemRoot`, Cargo cannot resolve the registry's host name. Without
  `USERPROFILE`, Cargo and rustup cannot find their homes.
- **Dep-info paths** carry backslashes and a drive letter. Cargo escapes
  only a space, as `\ `, on every platform, so any other backslash is
  read as part of the name, and `D:\...` counts as absolute.
- **Paths are compared after `canonical`**, which gives `D:/...` with
  forward slashes, as the store does everywhere else on Windows.

The `windows` workflow checks it with the memchr fixture from
`tests/cargo`:

- a cold build, and the program's answer;
- a warm build that takes the Rust library from the store;
- an Andlang-only edit that does the same, with the new answer;
- a Rust edit that rebuilds it, with the new answer;
- rustc for the MSVC target, which is refused with that advice.

The rest of `tests/cargo` is a POSIX program and does not run there.
Before these changes, the same step failed in two ways. Cargo could not
resolve crates.io, and the build rejected `D:\a\...` in Cargo's dep-info
as a relative path.

## Limits of this version

- **`extern "C"` only.** No Rust API is projected into Andlang, so the
  boundary is hand-written on both sides.
- **crates.io only.** A package named from another registry, or from git, is
  not supported.
- **One `andlang.cargo.lock` per program.** Programs in one workspace can pin
  different versions of a crate. Cargo would unify them across a workspace.
- **Most `-sys` crates have build scripts**, so their library is not stored
  for reuse and Cargo runs on every build, as with any build script.
- **Copies of packages built together are kept** in the scratch area, one
  per distinct version of each package, until collection removes the area.
- **Host target only.** A Cargo configuration whose `build.target` names
  another target is refused before Cargo runs (see "What fails the
  build"). Cross-compiling needs targets in andlang-build itself first.
- **Tools named in Cargo config.** A `build.rustc`, wrapper or linker set in
  a config file is covered by the config's text, not by that tool's
  contents.
- **Under a parent's jobserver, Cargo holds one store slot.** Its further
  jobs count against the parent's tokens, not the store's slots, which
  bound builds that share no parent.
- **Cargo's registry and git caches** in Cargo's home are outside the
  store's accounting.
- **On Windows**, the GNU Rust toolchain only (see "On Windows"), and
  `tests/cargo` runs only on Linux and macOS.
