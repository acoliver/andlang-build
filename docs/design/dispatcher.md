# The `andlang` dispatcher and the installed layout

`cmd/andlang` is the `andlang` command of an installed toolchain
(acoliver/andlang#19, part A). It is a thin dispatcher written in Andlang.
`scripts/install.sh PREFIX` builds everything from the C seed and installs:

```
PREFIX/bin/andlang                 the dispatcher
PREFIX/bin/cargo-andlang           `cargo andlang`, which runs `andlang cargo`
PREFIX/lib/andlang/compiler        the compiler
PREFIX/lib/andlang/compiler.rev    the compiler's source revision
PREFIX/lib/andlang/andlang-build   the store-backed build tool
PREFIX/lib/andlang/std, runtime    the standard library and runtime
PREFIX/lib/andlang/files           what the installation put in PREFIX
```

An install replaces `PREFIX` whole and keeps its mode. It is refused
if `PREFIX` holds any other file, at any depth, before the builds or after
them. An `andlang-NAME` extension is such a file. `files` lists what the
installation owns, and `lint/files` what `scripts/install-lint.sh` added.
An installation from before these lists may hold what the new one installs.
When replacing a directory, the installer copies its checked `lint` tree
into the new installation, leaving the old one intact for rollback. For
lint installed before the lists, it writes `lint/files` so the next install
can still recognize those files.
`.DS_Store` files are not counted. A tree that cannot be listed, or holds a
file name with a newline, is refused too. Only listed files are deleted from
the earlier tree: if a program adds one after the last check, the rest of
that tree is kept and the install says where.

The replacement is two moves, so for a moment there is no `PREFIX`. An
install killed there leaves the earlier tree in `PREFIX.install.XXXXXX/old`.
The next install stops and names it, as does one that finds another between
its moves. There is no lock: installs into one `PREFIX` are to be run one at
a time. If another program makes a directory at `PREFIX` between the moves,
`mv` puts the new tree inside it. The install takes it out again and fails,
but one killed before that leaves a `stage-XXXXXX` directory there.
`scripts/install-lint.sh` replaces `lint` in the same way.

The installed tree needs nothing from this repository. The dispatcher
finds the rest from its own resolved path (`_NSGetExecutablePath` on
macOS, `/proc/self/exe` on Linux). It sets `ANDLANG_STD_DIR` and
`ANDLANG_RUNTIME_DIR` to the installed copies unless the environment
already names others, and tells the build tool which compiler to use.
This is the installed layout proposed in acoliver/andlang#26, provided
from the toolchain side until the compiler finds std itself.

## What goes where

| Invocation | Goes to |
|---|---|
| Anything the compiler accepts, and every usage error it reports today | the compiler, unchanged |
| `andlang build`, `run`, `test`, `check` or `fmt` with no file, in or below a directory holding `andlang.toml` | `andlang-build`, for the selected packages ([workspaces](workspaces.md)); all but `fmt` go through the shared store |
| `andlang metadata`, `lock`, `tree`, `why`, `new`, `init`, `clean`, `add`, `remove`, `explain`, `ledger`, `generate`, `install`, `uninstall`, `bench`, `package`, `metrics`, `lint`, `doc` | `andlang-build`, the same command |
| `andlang cargo run`, `andlang cargo test` | `andlang-build cargo ...`, the managed edit loop ([cargo-andlang.md](cargo-andlang.md)); `cargo andlang ...` arrives here too |
| `andlang cargo-shim ...` | `andlang-build cargo-shim ...`, which the build script of an exported crate runs ([cargo-export.md](cargo-export.md)) |
| `andlang cache ...` | `andlang-build cache ...` |
| `andlang action ...` | `andlang-build action ...`, the action protocol for other build systems ([actions.md](actions.md)) |
| `andlang --version`, `andlang version` | the dispatcher: its version and tool protocol, the compiler's path and revision, the build tool's path |
| `andlang NAME ...`, `NAME` not a built-in command | `PREFIX/lib/andlang/andlang-NAME`, if installed |

On Unix every route ends in `execve`, so the process id, arguments, environment,
working directory, standard streams, signals and exit status are those of
the tool. The dispatcher only takes over invocations the compiler rejects:
`build`, `run` and `check` without a file were usage errors, and a
directory without `andlang.toml` still gets the compiler's own error. A
command that names a file or a directory goes to the compiler as before,
so `andlang check .` and `andlang check src/main.and` are unchanged.

Tools are looked up only in `PREFIX/lib/andlang`. Never in `PATH`, never in
the working directory, so a checkout cannot put a program behind a
command. A built-in command cannot be shadowed by an installed tool of the
same name, and a name with `/` or a leading `.` is never a tool. The
compiler's commands are `run`, `build`, `check`, `emit-c`, `test`, `ir`,
`decls`, `types`, `flow`, `interp`, `core`, `facts`, `og`, `og-census`,
`oc`, `oc-mir`, `oc-census`, `fmt`, `lex` and `parse`. `cmd/andlang` holds
this list, and `scripts/cli.sh` fails if the pinned compiler has a command
that is not in it. Section 3 of `tests/cli` installs `andlang-check`,
`andlang-facts` and `andlang-og` and checks that the compiler still answers
all three.

## The tool protocol, version 1

The dispatcher and the tools it starts (`andlang-build` and any
`andlang-NAME`) agree on a protocol, numbered so that a dispatcher and a
tool from different installations find out rather than misread each
other. Version 1 is what the dispatcher has always done, written down:

| Part | Version 1 |
|---|---|
| Request | The arguments after `andlang`, unchanged, for `andlang-build`; the arguments after `NAME` for `andlang-NAME`. The working directory and environment of the caller |
| Added environment | `ANDLANG_PROTOCOL=1`, replacing any value the caller had; `ANDLANG_COMPILER`, the installed compiler, unless the caller names one; `ANDLANG_STD_DIR` and `ANDLANG_RUNTIME_DIR`, the installed copies, unless the caller names others |
| Response | The tool's own exit status: 0 success; 1 the work failed (a test, a compile error); 2 a usage or setup error; 101 a panic or a Rust compile error under `andlang cargo`; a signal as the shell reports it. Standard output carries results (program output, `metadata` JSON, test reports), standard error carries progress and diagnostics |
| Cancellation | On Unix the tool is the process the caller started, so its signals reach it directly. On Windows the tool is a child of that process, and ending the dispatcher does not end it |
| Diagnostics | The compiler's `--error-format=short`, or its JSON lines with `--error-format=json`, passed through unchanged |

The formats a tool writes carry their own versions: `metadata` JSON
(`version` 1), `build.json` (`schema` 2), the store (`v1`), action keys
(`schema`), and the install record (`version` 1).

A tool that does not speak the dispatcher's protocol exits 2, naming both
versions:

```
andlang-build: the `andlang` that started this speaks tool protocol `2`,
and this andlang-build speaks 1. They come from different installations:
install the toolchain again so they match
```

Run directly, with `ANDLANG_PROTOCOL` unset, a tool works as before. A
missing tool is named: "this installation is incomplete:
`PREFIX/lib/andlang/andlang-build` is missing. Install the toolchain
again". A compiler named by `ANDLANG_COMPILER` that cannot be run is
reported as that, and `--version` gives its revision as unknown. Tools from
elsewhere (`andlang-NAME`) receive the variable and may check it the same
way.

## Tests

`scripts/cli.sh` installs into a temporary prefix and runs `tests/cli`.

1. **Old behavior unchanged.** 22 invocations run twice, once through the
   compiler with std and the runtime set as the dispatcher sets them, once
   through `PREFIX/bin/andlang`. Standard output, standard error and exit
   status must be identical. The cases are:
   - no arguments, an unknown command and an unknown option;
   - `run` from the same and another directory, through a path with a
     space and `ü`, with arguments after the file and after `--`;
   - a program's own exit status (3), a panic (101), and standard input;
   - `check` with and without errors, `emit-c`, `lex` on two files,
     `parse`, `fmt --check`, a failing `test`, `interp`, `build -o`;
   - `build` without a file outside a package, `--lib` on `run`, and a
     missing file.
2. **New behavior.** `--version`; `build` and `run` in a package going
   through the store, with arguments after `--`; a compiler option with no
   file in a package (the build tool's usage error); `cache status`.
   `test` in a package, with and without a filter, must print the same
   report and exit with the same status as the compiler's own `test` on
   that package; the program and its test program keep separate views.
   `check` in a package must give the compiler's own diagnostics and
   status for an error, and writes nothing into the package.
3. **Where tools come from.** An installed `andlang-hello` runs with its
   arguments. An installed `andlang-check` does not replace `check`.
   `andlang-evil` in the working directory and in `PATH` is not run, and
   the compiler reports the unknown command. A command containing `/` is
   not looked up.

4. **The protocol** (section 17). `--version` names it. A stand-in build
   tool sees `ANDLANG_PROTOCOL=1` even when the caller set 7, the
   installed compiler and the arguments. Compiler-only invocations
   start no build tool. A missing build tool is named. The real
   `andlang-build` refuses protocol 7 when run directly, and works
   through the dispatcher in the same environment.

Startup, sizes and the libraries each program loads are measured by
`scripts/measure.sh`. The results are in
[2026-12-12-startup.md](../results/2026-12-12-startup.md). The dispatcher
adds about 1.8 ms to a compiler call on a loaded M4 Max and 0.14 ms in a
Linux container.

On Windows x64 the dispatcher uses CreateProcess, waits for the child and
forwards its status. The tool has a process id of its own, and it and the
processes it started keep running if the dispatcher is terminated. The
compiler and driver have the same installed locations with an .exe suffix.

## Not yet

- The rest of #19's table beyond [workspaces](workspaces.md).
