# Examples and integration tests

Status: built, for acoliver/andlang#19 ("Select lib/bin/examples" and
"Cover unit/integration/doc tests"). Checked by `tests/cli` section 21.

A package may hold programs besides its own:

```
mylib/
  andlang.toml
  src/lib.and
  examples/show.and      # a program: andlang run --example show
  tests/round_trip.and   # @test functions: run by andlang test
```

Each is one file, `NAME.and`, or a directory `NAME/` whose root module
is `main.and`, with its other modules beside it, as Cargo's
`examples/NAME/main.rs`. `NAME` is `[a-z][a-z0-9_]*`.

- **Mistakes are errors naming the path,** so a program is never
  silently skipped: any other name, a directory without `main.and`, and a
  name used both ways.
- **Other files are ignored,** such as one with another extension.

## How one is built

The compiler builds packages, and §9 lets one package import another
only if it is a library. So each example or test file becomes a small
package that andlang-build writes, then builds through the store like any
other:

```
mylib/target/andl/examples/show/
  andlang.toml           # written by andlang-build
  src/main.and -> ../../../../../examples/show.and
```

- **`[package]`** has the file's name, version `0.0.0` and the package's
  own `edition`, since the edition chooses the language the file is
  written in. When the package names a `language-version` (`v0.1` or
  `v0.2`), the synthetic manifest carries it after `edition`; without
  one the manifest is exactly as before. This applies to
  `program_package` (doc tests) as well as to examples, tests and
  benchmarks. The pinned compiler has no `language-version` support
  yet; the build only prepares to carry the key.
- **`[dependencies]`** has the package itself, under its own name, when it
  is a library package, and each of its Andlang path dependencies, by
  absolute path. An example imports them as the library does.
- **`src/main.and`** is a relative symbolic link to the file. For a
  directory, `src` itself links to it, so its modules are the package's.
  Nothing is copied, so an edit is seen at once, and moving the checkout
  keeps it working. A name that changes from one form to the other gets
  the other layout; removing the old one never follows a link.

The manifest is rewritten only when its bytes would change, so an
unchanged example is a store hit like any program.

The compiler names the files it reads relative to the package it builds,
so its diagnostics would say `src/main.and`. andlang-build maps that name
back to `examples/show.and` or `tests/round_trip.and` in a failed build,
and in the output of a failing test. For a directory, each of its files
is mapped, so an error in a module names `examples/report/fmt.and`.

## Checking targets

Run these in a package or workspace, with `-p NAME` or `--workspace` to
select members. Naming a file or directory, as in `andlang check .`,
still calls the compiler directly.

| Command | What it checks |
|---|---|
| `andlang check` | Each member's ordinary program or library, without its `@test` bodies |
| `andlang check --tests` | Each member in test mode, then its integration tests |
| `andlang check --example NAME` | Just the named example |
| `andlang check --examples` | All examples |
| `andlang check --all-targets` | Each member in ordinary and test mode, then integration tests, examples and benchmarks |

The test harness replaces `main`, so checking both modes catches errors
in `main` as well as in tests. Integration tests need no `main`. Examples
and benchmarks are checked as ordinary programs. Use `--all-targets` to
include examples and tests together. Doc tests belong to `test --doc`.

Checks use the target packages above, including their manifests and
source links. They do not compile C, link or run a program. Test mode
writes temporary C units in the store because the compiler's `check`
cannot include tests. Only diagnostics are kept. Both fresh and cached
diagnostics name the original source, including in JSON. `tests/cli`
section 11 and `tests/compare` section 4 cover target selection.

## Commands

| Command | What it does |
|---|---|
| `andlang build --example NAME` | builds that example |
| `andlang build --examples` | builds every example |
| `andlang run --example NAME [-- ARGS]` | builds and runs it |
| `andlang test` | the package's own tests, then each file in `tests/` in name order, then builds every example |
| `andlang test --test NAME` | that integration test only |
| `andlang test --test NAME --no-run` | builds just that integration test without running it |

Use `--example NAME`, `--test NAME` or `--bench NAME` only once per
command. To select every example, use `build --examples` or `check
--examples` instead of `--example NAME`. `run` takes just one example.

- **Broken examples fail `andlang test`,** as in Cargo, so an example cannot
  quietly stop compiling.
- **A test filter** (`-- FILTER`) applies to the package's own tests and
  to every integration test. Each test program reports on its own. A
  filter need select tests in only one of them, but one it must, or the
  run fails naming it.
- **The run stops at the first test program that fails,** as Cargo's does
  by default, before any examples are built.
- **Examples are built as programs** under `test`. A test build would make
  a test program, whose harness replaces `main`, and a broken `main` would
  pass. The tests caught that.
- **`--example NAME` in a workspace** looks through the selected members,
  and exactly one must have it.

## What the tests show

`tests/cli` section 21 (+7), on a library with an example and an
integration test:

- `run --example` builds the example, which imports its library, and
  passes its arguments;
- building it again takes every step from the store, and its manifest is
  not rewritten;
- `test` runs the library's tests, then the integration test, then builds
  the example;
- `--test` runs one integration test, and a filter that matches in one
  test program only passes, while one that matches nowhere fails;
- a failing integration test is reported at its own file and line, as
  is an example that does not compile, under `test` and `build
  --examples` both;
- a file name that cannot name a program is an error, and so is an
  example or test that is not there.

Two negative controls fail their checks: without the path renaming, the
two file-and-line checks fail; without the library in the written
manifest, six checks fail.

Section 21b (+4) covers directories:

- an example with a module of its own runs;
- an error in that module names its file;
- a name can change from a file to a directory;
- a name used both ways is an error, and so is a directory without
  `main.and`;
- an integration test of two files runs, and a failure names its file.

Two more negative controls fail one check each: mapping only `main.and`
in diagnostics, and keeping the old `src` directory when a file becomes
a directory.

## Limits

- **Andlang path dependencies only.** A Cargo provider of the package
  reaches an example through the library, but the example cannot import
  a Cargo crate directly.
- **No dev-dependencies.** The compiler's manifest has no such table, so
  a test or example uses only what the package depends on.
- **Not checked by `lint` or `metrics`,** which read `src/` only.
- **An executable package's** examples and tests cannot import it, since
  §9 makes only libraries importable. They can use its dependencies.
