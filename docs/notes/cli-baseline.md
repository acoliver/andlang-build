# Current `andlang` CLI baseline

Source: acoliver/andlang at 1e29aaf (2026-12-07), `compiler/src/main.and`
and `compiler/src/driver.and`. This is the behavior the new dispatcher must
preserve (#19 section A). Convert each row into a black-box fixture once the
toolchain repository exists.

## Commands

| Command | Form | Handled in |
|---|---|---|
| `fmt` | `andlang fmt [--check] FILE...` | `fmt.fmt_command`, parsed before the general options |
| `lex`, `parse` | `andlang lex\|parse FILE...` (needs at least one file) | `dump_files`; `== FILE` header when more than one file |
| `run`, `build` | `andlang run\|build [OPTIONS] FILE [-- ARGS]` | `exec_command` |
| `check` | `andlang check [--fix] [--lib] FILE` | `check_command` |
| `emit-c` | `andlang emit-c [--lib] FILE -o OUT` | `emit_c_command` |
| `test` | `andlang test FILE` | `exec_command` |
| `interp`, `core` | `andlang interp\|core FILE` | `interp_command` |
| `ir`, `flow`, `decls`, `types` | porting and debugging dumps | `*_command` |

`FILE` can be a single `.and` file or a package directory (the bootstrap
uses `build --release compiler -o andlang`).

## Options (driver.and `parse_options`)

| Option | Meaning | Restriction |
|---|---|---|
| `--release` | C flags `-O2` instead of `-O1 -DAND_COUNT_ALLOCS` | |
| `--contracts=none\|safety\|all` | contract level 0, 1, 2 | other values are a usage error |
| `-o PATH` | output path | missing value is a usage error |
| `--lib`, `--lib=static`, `--lib=shared` | library instead of executable | build, check, emit-c only |
| `--fix` | apply machine-applicable fixes | check only |
| `--error-format=short\|human` | diagnostic format; human is not ported | |
| `--` | everything after goes to the program | |

Any other argument starting with `-` is `unknown option`. The first bare
word is the command, the second is the file, and later bare words are
program arguments.

## Exit status

- `2`: usage error (`andlang: MSG` plus the usage line on stderr), or a
  file that `lex`/`parse` cannot read (`error[E0003]`).
- `1`: `lex`/`parse` found errors.
- Other commands return their own status; `run` forwards the program's.

## Environment

| Variable | Effect |
|---|---|
| `CC` | C compiler command, split on whitespace; default `cc` |
| `ANDLANG_CACHE_DIR` | build cache root; default `.andlang-cache` beside the source |
| `ANDLANG_STD_DIR` | standard library sources; default `stage0/std` (relative to cwd) |
| `ANDLANG_RUNTIME_DIR` | C runtime headers; default `stage0/runtime` (relative to cwd) |

Fixed C flags: `-std=c11 -g -fno-strict-aliasing -fwrapv -ffp-contract=off -w`.
Cache keys use 64-bit FNV-1a over the C text, compiler command and flags.

## Observed on this Mac (Apple clang 17, PATH=/usr/bin:/bin, no Rust)

| Step | Wall time |
|---|---:|
| `cc ... bootstrap/andlang.c` to `andlang0` | 28.3 s |
| `andlang0 build --release compiler -o andlang1` | 9.8 s |
| `andlang1 run tests/run/hello.and` | prints `Hello, world!`, exit 0 |

Single runs, machine load not controlled, not reference-protocol numbers.

The build put a 45 MiB cache (333 entries under `objects/`) in
`compiler/src/.andlang-cache`, and a second cache in
`tests/run/.andlang-cache` for hello world. Each entry file's directory gets
its own cache, so every checkout and every test directory starts cold. That
is the fan-out the shared store (#20) replaces.

## Consequences for the dispatcher

- Defaults for `ANDLANG_STD_DIR` and `ANDLANG_RUNTIME_DIR` are relative to
  the current directory, so the compiler only works from the andlang repo
  root unless those are set. The toolchain needs an installed layout (or
  the compiler agent needs to resolve these relative to the executable).
  Raise with the compiler agent.
- `fmt`, `lex` and `parse` bypass `parse_options`; the dispatcher must
  forward them untouched.
- Unknown commands exit 2 today. External subcommands (#19) must not change
  the status or message for existing commands.
