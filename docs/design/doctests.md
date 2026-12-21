# Doc tests

Status: built, for acoliver/andlang#19 ("Cover unit/integration/doc
tests"). Checked by `tests/cli` section 22. Generated documentation
is `andlang doc` (`docs.md`), which shows these blocks without their
hidden lines.

Doc comments are Markdown ([lex.comment]). A fenced code block in one is
an example of use, and `andlang test` compiles and runs it, so an example
in the documentation cannot quietly stop working:

````andlang
/// Doubles `x`.
///
/// ```
/// import mylib.{twice}
/// assert_eq(twice(2), 4)
/// ```
pub fn twice(x: i32) -> i32 {
    x * 2
}
````

## Which blocks

- **Only in a library package's `src/`,** since a doc test imports the
  package as its users do, and §9 lets only a library be imported.
- **Code blocks fenced with three backticks** in `///` and `//!` comments
  are read. A block is a test unless its info string names another
  language, such as `text`, `toml` or `sh`.
- **Recognized words** in the info string, separated by commas or spaces,
  are `andlang`, `no_run`, `should_panic`, `compile_fail`, `ignore` and
  error codes such as `E0401`. Any other word means the block is not
  Andlang, and it is not a test.
- **Comments, not text.** A doc comment is a line comment starting with
  `///` or `//!`. The file is scanned with the string literals the
  compiler's parser reports (`andlang parse`), and with `/* */` comments
  followed, so a `///` inside a multi-line string or a block comment is
  not one.

| Info string | What `andlang test` does |
|---|---|
| none, or `andlang` | builds and runs it; it must exit 0 |
| `no_run` | builds it only |
| `should_panic` | builds and runs it; it must panic (exit status 101) |
| `compile_fail,E0401` | builds it; the build must fail and report every error code named |
| `ignore` | reports it as ignored |

A `compile_fail` block must name at least one error code, because a
block that fails for any reason, a typo included, would otherwise pass.
Rust accepts `compile_fail` alone and checks codes only on nightly; here
the code is required. Naming a code without `compile_fail` is also an
error. Both errors give the file and the line of the fence, and stop the
run before any test is built. When the block passes, the expected error
is not printed. When it fails, the report shows the build's error at its
line and column in the source and says which codes were expected and
which were reported, or that the block built.

## The program

- **Hidden lines.** A line `#` or `# CODE` in a block is compiled as
  `CODE`, and the documentation tool will hide it. This lets an example
  carry set-up its reader does not need.
- **No `fn main`.** Then the block's `import` lines are put first and the
  rest becomes the body of `fn main`, as Rust does.
- **A `fn main`.** A block with one is compiled as written. A block that
  declares other items must write its own `main`.
- **Imports.** None are added. A block imports what it uses, as a user's
  program would.

Each block is built as a program of its own, a package that andlang-build
writes under `target/andl/doctests/NAME/`, as examples are
(`targets.md`): `src/main.and` holds the program, and the dependencies
are the package and its path dependencies. Builds go through the store,
so an unchanged block is a hit at every step.

Line numbers are kept: an error or a panic in a block is reported at its
line and column in the source file, not in the written program.

## Commands

- `andlang test` runs doc tests after the integration tests and before
  building the examples.
- `andlang test --doc` runs only the doc tests. It cannot be combined
  with `--test NAME` or `--no-run`, since both skip doc tests. To build a
  single block without running it, mark its fence `no_run`.
- A filter (`-- FILTER`) matches a doc test's name, `src/lib.and:12`,
  which is the file and the line of its opening fence.

The report has the same form as the test harness's: `running N doc
tests`, a line for each, the output of each failure, and `test result:
ok. P passed; F failed; I ignored`.

## What the tests show

`tests/cli` section 22 (+5) uses `tests/cli/fixtures/doctests`, a library
whose doc comments hold a block of each kind, a `text` block, and fenced
blocks inside a multi-line string and a block comment:

- the five blocks run by their modes, and the other three are not tests;
- a block without `main` becomes its body, with its hidden line;
- `--doc` runs only doc tests, a repeat takes them from the store, and
  their programs are not rewritten;
- a filter selects a test by file and line, and one that selects nothing
  fails;
- a block that does not compile, one that panics and a `should_panic`
  block that returns each fail, at their line and column in `src/lib.and`;
- a block with no closing fence is an error naming its line;
- a `compile_fail,E0401` block passes without printing its error; with
  another code it fails, showing the error at `src/lib.and:58:21` and both
  codes; changed so that it builds, it fails saying so;
- `compile_fail` with no code, and a code without `compile_fail`, are
  errors naming the fence's line.

Three negative controls each fail their checks: string literals not
skipped (four checks), block comments not followed (four), and columns not
shifted past the comment marker (one).

## Limits

- **Backtick fences only.** `~~~` fences and indented code blocks are not
  read.
- **One program per block.** Rust 2024 joins doc tests into one program to
  build them faster. Here each block is a build of its own, and the store
  makes a repeat run cheap.
- **`compile_fail` checks error codes, not messages or places.** A block
  that fails with the right code at another line still passes.
- **Executable packages** have no doc tests, as in Rust.
