# The `andlang` dispatcher and the installed layout

`cmd/andlang` is the `andlang` command of an installed toolchain
(acoliver/andlang#19, part A). It is a thin dispatcher written in Andlang.
`scripts/install.sh PREFIX` builds everything from the C seed and installs:

```
PREFIX/bin/andlang                 the dispatcher
PREFIX/lib/andlang/compiler        the compiler
PREFIX/lib/andlang/compiler.rev    the compiler's source revision
PREFIX/lib/andlang/andlang-build   the store-backed build tool
PREFIX/lib/andlang/std, runtime    the standard library and runtime
```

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
| `andlang build`, `run`, `test` or `check` with no file, in or below a directory holding `andlang.toml` | `andlang-build`, through the shared store, for the selected packages ([workspaces](workspaces.md)) |
| `andlang metadata`, `tree`, `why`, `new`, `init`, `clean`, `add`, `remove`, `explain`, `ledger`, `generate` | `andlang-build`, the same command |
| `andlang cache ...` | `andlang-build cache ...` |
| `andlang --version`, `andlang version` | the dispatcher: its version, the compiler's path and revision, the build tool's path |
| `andlang NAME ...`, `NAME` not a built-in command | `PREFIX/lib/andlang/andlang-NAME`, if installed |

Every route ends in `execve`, so the process id, arguments, environment,
working directory, standard streams, signals and exit status are those of
the tool. The dispatcher only takes over invocations the compiler rejects:
`build`, `run` and `check` without a file were usage errors, and a
directory without `andlang.toml` still gets the compiler's own error. A
command that names a file or a directory goes to the compiler as before,
so `andlang check .` and `andlang check src/main.and` are unchanged.

Tools are looked up only in `PREFIX/lib/andlang`. Never in `PATH`, never in
the working directory, so a checkout cannot put a program behind a
command. A built-in command cannot be shadowed by an installed tool of the
same name, and a name with `/` or a leading `.` is never a tool.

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

The cost of the extra `exec` was about 1 to 2 ms per call on an M4 Max
(200 runs each of `lex` on an empty file, at a load average of 27 to 39).
Indicative only.

## Not yet

- The rest of #19's table beyond [workspaces](workspaces.md).
- A versioned request and response protocol between the dispatcher and the
  tools. Today the protocol is the command line and exit status.
- Windows (`CreateProcess` has no `exec`; the dispatcher will have to wait
  for the child and forward its status).
