# Build driver v0: two coarse actions over today's compiler

Status: implemented in `pkgs/build` and `cmd/andlang-build`; checked by
`tests/first-result` (`scripts/first-result.sh`, run in CI).

The compiler today offers one stable product to an outside driver: `andlang
emit-c PACKAGE -o FILE`, a self-contained C translation unit for the whole
program with the runtime included. v0 builds on that and nothing else, so
that the store, keys, views and traces can be exercised now and keep their
shape when finer actions arrive (acoliver/andlang#3, #4).

## Actions

| Action | Key inputs | Output |
|---|---|---|
| `emit-c` | key schema; digest of the compiler binary, every `std/*.and` and every `runtime/*.h`; release or debug; contract level; whether it is the test program; for each package in graph order: name, manifest digest, every `src/**/*.and` path and digest, dependency aliases with package indices | the units of `emit-c --units` (acoliver/andlang#29), `common.h`, the unit list, the `@link` library list, and the compiler's `cflags` and `ldflags` |
| `cc-compile`, one per unit | key schema; the unit's name and blob; the common header's blob; every header the unit reads, by path and digest, with those in the C compiler's own directories as one digest; digest of the C compiler command, its program and its `--version` output; the compile arguments, which are the compiler's `cflags` plus `-c UNIT -o OBJECT`; the C tools' environment, when any of it is set | `unit-NNNN.o` |
| `link` | key schema; every object's name and blob in link order; the C compiler digest; the link arguments, which are the objects followed by the compiler's `ldflags`; every file the linker could take for each `-l` name, by file name and digest; the C tools' environment, when any of it is set | `program`, stored executable |
| `check`, for the `check` command only | key schema; the compiler, std and runtime digest; release or debug; contract level; test mode and diagnostic format; the packages, as for `emit-c` | `diagnostics`: what the compiler printed for a package it accepted, which is its warnings or nothing |

### The C tools' environment

When `CC` has arguments, the C compiler digest also covers the files they
name, through nested response files. An object or program is not stored if
one of these files changed while it was made; the build starts again and
reads them again, three times at most. A file that an option tells the tools
to write, such as the one after `-MF` or in `-Wl,-map,FILE`, is not an
input. It is not an output either: only a run of the tool writes it, so a
build that takes the object from the store does not. Every unit is compiled
with the same `CC`, so each compile writes over the file the last one left.

The C compiler runs in a directory of the store, where a relative path in
`CC` does not name the file it names in the package. A response file named
that way is refused with a message that asks for its full path. A relative
`-include` fails in the C compiler, which does not find the file. A relative
`-I` or `-L` finds nothing in the package either; name the directory by its
full path.

The headers a unit reads are in the key of its compile. Once `emit-c` has
written the C, the C compiler lists them with `-M` and the flags of the
real compile. It runs once for each `-arch` in `CC`, because clang lists
the headers of one architecture at a time. GCC also gets
`-fno-canonical-system-headers`: without it, it can name a header by its
resolved path, which does not show that a symlink on the way was changed.
Units with the same preprocessor lines share one list. The store remembers
each list with the identity of every header and the paths where a new file
would be found first, so a build that changes none of them does not run the
C compiler for it. An object is not stored if one of its headers changed,
or such a file appeared, while it was compiled. The places searched for a
header that is tested for with `__has_include` are remembered too, so the
unit is listed again when one appears. If a macro names the header, or stands
for `__has_include` itself, those places are not known. The list is then
not stored, and the units compile again on every build. If a header, or a
file that `CC` names, contains `__TIMESTAMP__`, the modification times of
those files are in the key too, since the object then holds one.

The C compiler, the linker and dsymutil run with a cleared environment.
They get `PATH`, `HOME` and `TMPDIR`, which they need to run. A compiler
that is a wrapper script can read its settings from `HOME`, so its value is
part of the C compiler's identity. They also get these variables, when set, and
each one set is recorded by name and value in the key of every compile,
link and dsym (`toolchain.CC_KEYED`):

| Variables | Why |
|---|---|
| `SDKROOT`, `DEVELOPER_DIR`, `MACOSX_DEPLOYMENT_TARGET` | which SDK and tools, and the oldest macOS the program runs on |
| `CPATH`, `C_INCLUDE_PATH`, `LIBRARY_PATH`, `COMPILER_PATH`, `GCC_EXEC_PREFIX` | where headers, libraries and GCC's own programs are found |
| `LD_LIBRARY_PATH` | which shared libraries the tools load |
| `SOURCE_DATE_EPOCH`, `CCC_OVERRIDE_OPTIONS` | timestamps in objects, and options Clang adds to every run |

Any other variable does not reach them, so it cannot make a stored result
wrong, and setting it leaves every result a hit. Before this, the tools
inherited everything and no key recorded it: a build with
`MACOSX_DEPLOYMENT_TARGET=12.0` took from the store the program linked for
macOS 26.0. `explain` names a variable that changed, such as `env
MACOSX_DEPLOYMENT_TARGET: added, 12.0`.

Known limits:

- **`PATH`** is not in the key as such. What it changes for a link is
  which `ld` the C compiler runs: GCC's collect2 looks for it on `PATH`,
  Apple's clang uses its own by full path. The link key records, by path
  and digest (`ld` in the trace), the linker `cc -print-prog-name=ld`
  names, which is remembered in the store per C compiler, `PATH` and keyed
  variables, and for GCC also the first `ld` on `PATH`: on GitHub's Ubuntu
  runner GCC names `/usr/bin/x86_64-linux-gnu-ld` and runs the `ld` on
  `PATH`. So a
  different `ld` first on `PATH` relinks under GCC and changes nothing
  under clang, as `tests/cli` checks against a direct `cc` link. Other
  programs found on `PATH`, such as an assembler, are not recorded. Nor is
  a compiler that a wrapper script picks from `PATH`, unless the wrapper's
  `--version` or `-dumpmachine` output changes with it.
- **`TMPDIR`** is not in the key of a compile or a link. A wrapper that
  behaves differently for another `TMPDIR` still gets the results stored
  before.
- **`HOME`** unset and `HOME` empty give the C compiler the same identity,
  though a wrapper can tell them apart.
- **`-MD -MF FILE` in `CC`** on macOS: when no list of the linker's search
  directories is remembered, the tool gets one by running `CC` on an empty
  file. That run writes FILE too, which then describes the empty file.
- **The target** is what `cc -dumpmachine` names, remembered in the store
  the same way, and recorded in the keys of the actions that run the C
  compiler: `cc-compile`, `link`, and the C parts of a managed provider and
  a Cargo shim archive (`target` in the trace). Clang's `--version` names
  its target already, so for clang it tells nothing new apart, although
  every such key differs once from those made before. GCC's does not,
  and a GCC built for another target can print the same `--version` under
  the same name, so before this the store gave one GCC the objects of the
  other. `tests/cli` puts such a compiler first on `PATH` and checks that
  it compiles and links again, then that the first compiler's results are
  hits. The name is treated as opaque: Apple's clang includes the kernel
  version in it, as in its `--version`. A C compiler that cannot answer,
  such as a wrapper that only compiles, records no target, and its
  identity stands as before. `emit-c` and `check` keys do not include it,
  because the compiler's C does not depend on the target.
- **Libraries** named by `-l`, from `@link` and from a Rust provider, are
  keyed by their bytes. For each name, the link key records every file the
  linker could take for it (`libNAME.tbd`, `.dylib`, `.so` and `.a` on
  macOS; `.so` and `.a` on Linux; the import libraries, archives and DLLs
  GNU ld takes on Windows) in each directory it searches, by file name and
  digest: the `-L` directories of `CC` and the link, then `LIBRARY_PATH`,
  then the linker's own. Apple's other forms of `-l`, such as `-weak-lNAME`,
  count too, and so do options `CCC_OVERRIDE_OPTIONS` adds, except what a
  regular expression in it captures. Apple's linker lists its own with `-v`; elsewhere
  they are GCC's `-print-search-dirs` and GNU ld's `SEARCH_DIR`s. The list
  is remembered in the store per C compiler, and each file's digest by its
  identity, as a tool's is. Before this, a static library rebuilt in place
  gave a hit and the old program. `tests/cli` rebuilds one on
  `LIBRARY_PATH`, then puts one of the same name earlier in the search, and
  checks that each links again. Every candidate counts, not only the one the
  linker takes, so a change to any of them links again, once. Directories
  are not in the key, so checkouts with the same libraries share programs.
  A framework (`-framework`) and a library a linker script names are not
  covered.
- **Cargo** gets these too, in its key and in a target directory per set
  of values (`cargo.md`).
- **A variable not in the list** that a C tool needs is not passed. Such a
  build fails, or ignores the variable, and is never silently mixed with
  another.

Plain `check` runs the compiler's `check` without producing C, a program
view or a trace file. For [test targets](targets.md#checking-targets) it
runs `emit-c --units --test` instead and discards the units. The two
modes have separate store entries because the compiler skips `@test`
bodies in ordinary mode and replaces `main` in test mode.

- **A package the compiler accepts** is remembered. Checking it again with
  nothing it reads changed does not run the compiler, and prints the stored
  warnings again, so a warning does not disappear after the first run.
- **A package it rejects** is not remembered. Its diagnostics and exit
  status come from the compiler every time.
- **Paths in diagnostics** are relative to the package, so the stored text
  is the same in every checkout.
- **A build does not reuse a check, or the reverse.** `emit-c` runs the
  same front end again. Sharing it needs the compiler to expose that
  result (acoliver/andlang#3).
- **Diagnostic format.** The tool asks the compiler for
  `--error-format=short` unless the command was given
  `--error-format=json`, which it passes to `emit-c` and `check`. The
  tool maps target paths back to source paths on output. Its own
  progress lines stay text, as Cargo's do beside rustc's JSON. A stored
  check keeps its warnings in the format it was made in, so the JSON format
  is in its key, and in emit-c's. Keys for the short format are unchanged.
  Doc tests always ask for the short format, since they read the
  compiler's diagnostics themselves. `human` is refused: the self-hosted
  compiler has not ported it.

The compiler splits a program with more than 256 live functions into units
(`compiler/src/emit_split.and`); smaller programs are one unit. Compiles
run in parallel, as many as `available_parallelism`, and a compile another
process is producing is waited for without holding up the others.

Keys contain no absolute paths, checkout names, times or Git state. The
same sources in two directories give the same keys, which the first-result
check asserts. `emit-c` output was checked to be byte-identical across
checkout directories before relying on this.

The flags are the compiler's own (`compiler/src/driver.and` `cc_flags`):
`-std=c11 -g -fno-strict-aliasing -fwrapv -ffp-contract=off -w`, then `-O1
-DAND_COUNT_ALLOCS` for debug or `-O2` for release, then
`-DAND_CONTRACTS=2` for debug or `1` for release.

## Running an action

Look up the key; on a hit, use it. Otherwise take the key's producer lock,
look up again (another process may have finished meanwhile; reported as
`waited`), run the tool in a fresh directory under the store's staging
area, store the output, then publish under the store's shared GC guard.
The tool's working directory is removed whole afterwards: `clang -g` on
macOS leaves a `.dSYM` bundle beside the executable.

`cc-compile` and `link` run in that directory on the files' own names
(`common.h`, `unit-NNNN.c`, `unit-NNNN.o`, `program`), with the inputs
hard-linked from the build's pins.
Their debug information is made independent of the directory:

- clang gets `-fdebug-compilation-dir=.`; GCC gets
  `-fdebug-prefix-map=DIR=.`. The C compiler family is read from
  `--version`.
- On macOS the linker records each object's path and modification time in
  the executable's debug map. `-Wl,-oso_prefix,DIR/` makes the path
  relative, and `ZERO_AR_DATE=1` makes the time zero.

These flags are not in the keys, since they remove differences rather than
add them. With them, the same C gives the same object and executable bytes
in any directory, at any time and in any store; both end-to-end checks
assert this.

A static library is the exception. The Andlang compiler makes it and names
its one member after its own process id, so two runs give different bytes.

A compile error is printed with the compiler's exit status and nothing is
stored. The compiler's own statuses are kept: 1 for diagnostics, 2 for a
usage or setup error, 3 for a form not yet ported. Any other failure, of
the compiler or of the C compiler, the linker or a declared tool, exits 2.
The message starts with the tool and how it ended, such as `the C
compiler on unit-0000.c failed (signal 6):`, followed by what it printed.
A tool's own exit code meant nothing to the dispatcher's protocol
(`dispatcher.md`): a C compiler that aborted on Windows made `andlang
build` exit with 0xC0000409 and name nothing. `tests/cli` section 24
checks an exit 4 and a SIGABRT. `fmt` in a package follows the same rule
(section 17 crashes the compiler with SIGSEGV).

`run` and managed `cargo run` preserve a program's exit code. For a
signal, they return 128 plus the signal number, with one exception:
on macOS and Linux, managed `cargo run` ends by `SIGABRT` if the program
did. The Cargo suite checks exit 7 and `SIGABRT` in section 16. Section
87c distinguishes an abort from exit 134 for both `cargo run` and
`cargo test`.

`emit-c` reads the sources from the checkout, not from the store, so they
can change after the build hashed them. When the compiler exits, the build
reads the packages again. If a source or manifest differs, the build stores
nothing, because the C may match neither version, names the file, and
starts again from the text the files hold now: what finished before is a
hit. A library the link reads that changed while the program linked
(below) is handled the same way. After three tries the build fails, saying
the file kept changing. `check` has the same guard and fails at once, with
its own test (section 9 of first-result).

Before this check, an edit made while the compiler ran was stored under the
key of the old sources, and every later build of the old sources was handed
the new program. `tests/first-result` reproduces that with a compiler
wrapper that edits a source, and fails without the check. `cc-compile` and
`link` take their inputs from pinned store blobs, which cannot change.

## Views and traces

The executable is hard-linked to `PACKAGE/target/andl/<profile>/<name>`,
replacing any previous view by rename. Across filesystems it is cloned,
then copied; a copy is reported because its bytes belong to the worktree.

A hard link shares the blob's inode, so changing its mode or writing
through it changes the stored program for every checkout. A tool that
edits its input in place, such as `codesign`, must be given
`build --writable` (or `run --writable`). The program is then always a
clone or copy with the owner's write permission, made anew each build,
reported and traced as `cloned, writable` or `copied N bytes, writable`.
The copy is dated when it is made. A clone or copy otherwise keeps the
blob's time, when it was first stored, which can be older than the
sources, so make or Ninja would rebuild it every time; `tests/cli`
section 9b checks the date. Without it, `cache verify` finds such an edit as a blob that no longer
matches its digest, and the next build that pins it makes it again.
`tests/cli` section 9b edits a writable program in place and checks
that every blob still matches. Its control, linking as before, leaves
one blob that does not match.
`build.json` beside it records the store, every action's key, outcome
and output blobs, and how the view was made. A build that fails
replaces it with a trace that holds only `failed`, its status and
message, so nothing describes a program the build did not make.

### Explaining a build

Each step also records `inputs`: the JSON its key is the SHA-256 of, so
`key` can be checked against it. Every build, successful or not, first
renames the variant's trace to `build.prev.json` if that trace is of a
successful build. A failed build's trace is not kept, so the build after
a failure is explained against the last success. Before, only a
successful build kept the trace, and a failure in between lost the last
success (`tests/variants` section 3). A variant is
the program or the test program, in debug or release, each with its own
directory under `target/andl/`.

`andlang-build explain [--release] [--tests]` compares the two traces.
For each action that ran, it says why:

```
debug: 3 actions, 2 built, compared with the build before it
  emit-c: built
    contracts: was 2, now 0
  cc-compile unit-0000.c: built
    args 8: was -DAND_CONTRACTS=2, now -DAND_CONTRACTS=0
  link: hit, from the store
```

- **Inputs that differ** are named. Lists of `[name, blob]` pairs, such as
  source files and a job's input files, are compared by name, so a file
  added or removed is named as such. Short values show both sides.
  Digests are only named.
- **The same inputs as before** mean the result had left the store, or was
  never kept, as with a Rust library whose build is not reusable.
- **A damaged stored result** gives the store's reason.
- **Actions new to this build** are said to be new, and ones that are gone
  are listed.

`explain --json` prints the trace as written. For andlang-build itself,
44 actions, the trace is 49 KB, 54% of it inputs. The dispatcher sends
`andlang explain` and `andlang ledger` to the build tool.

Each action carries three offsets from the start of the build (schema 2):

- **`asked_ns`:** when the build asked for it.
- **`begin_ns`:** when its tool started, after waiting for a producer lock
  or a job slot. For a stored result this equals `end_ns`.
- **`end_ns`:** when it finished.

Schema 1 had a single `ns`. For parallel compiles that was the time from
the batch's start to the unit's end, so the summary line overstated each
unit's own time. The summary now shows `end_ns - begin_ns`.

`build --timings`, `run --timings` and `test --timings` print where the
time went:

- **Totals:** inputs, tool identification, and each phase. For compiles
  this includes how many ran at once on average and the longest wait for
  a slot.
- **Per action:** one row each, in start order, with start, wait and run
  time.

On the compiler itself (171 units, machine load not controlled), the
first `--timings` runs showed an average of 8.4 compiles at once with 16
slots. That report led to finding that tools inherited other jobs' slot
locks (`docs/design/store.md`, Job slots). With that fixed, 13.4 to 15.0
ran at once. A warm build took 0.126 s from start to program.

## Known limits of v0

- A Rust dependency built by Cargo adds a `cargo` action between `emit-c`
  and the compiles. Its design and limits are in [cargo.md](cargo.md).

- Any source change re-runs `emit-c` for the whole program. Only units
  whose C changed are compiled again, and the program is relinked. The
  store and keys are ready for finer actions; the compiler does not yet
  expose interfaces or read sets.
- The build depends on three compiler features added for it: `emit-c
  --units` (acoliver/andlang#30), `emit-c --test` (#32) and provider
  dependencies (#34). All three are merged, and the submodule is pinned to
  a commit on andlang `main`. The tool reads the C compiler and linker
  flags from `emit-c --units` (`cflags`, `ldflags`) rather than keeping
  its own copy, and refuses a units format version other than 1.
- The object is stored as well as the executable, so each distinct change
  costs about 75% more store bytes than with a combined compile and link
  (524 KiB against 296 KiB per change in the 20-worktree check). Keeping it
  is what lets a relink skip the compile, and it is what a debugger reads
  on macOS. Collection evicts it like any other blob.
- On macOS the executable's debug map names its objects by relative
  path, such as `unit-0000.o`, so the executable stays byte-identical
  across directories and stores. lldb resolves those paths against its
  own working directory, so on its own it finds no debug information.
  `--dsym` adds a cached `dsym` action that runs `dsymutil` beside the
  objects and links `NAME.dSYM` next to the program, and lldb then finds
  it from any directory.
  - **Cost:** on the compiler (171 units, machine loaded) dsymutil took
    1.7 s and wrote 16 MiB. Only `--dsym` builds pay it, as with Cargo's
    default of unpacked debug information on macOS.
  - **Stale bundles:** a build without `--dsym` removes an old bundle,
    which would describe another program.
  - **What a debugger sees:** the line tables name the generated C
    (`unit-0000.c`), not the `.and` sources, because the compiler emits no
    `#line` directives. Showing source text also needs the C, which the
    view does not provide. Source-level debugging of Andlang belongs to
    the compiler's debug information (D022).
- The compiler binary's digest is remembered in the store under its path,
  device, inode, size, modification time and change time, so it is hashed
  once per installed compiler, not once per build. The change time catches
  a tool rewritten in place with its modification time set back. Before
  this, hashing it took about 6.7 s of every build on the Linux CI runner.
  A warm no-op build is now about 16 ms on an M-series Mac, most of it `cc
  --version`, which could be remembered the same way.

## Tests

The [affected-test proposal](affected-tests.md) extends D022 with execution
dependencies and an opt-in comparison against fresh runs (#72).

`andlang-build test [-- FILTER]` builds the package's test program with
`emit-c --test` (acoliver/andlang#32) through the same three actions, into
`target/andl/PROFILE-test/`, and runs it as `andlang test` does
(`pkgs/build/src/tests.and`, a port of the compiler's `run_tests`): list the
tests, run each selected one in its own process, report failures with
their output. `tests/cli` requires the same standard output and exit
status as the compiler's own `test` on the package.
