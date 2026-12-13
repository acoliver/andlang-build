# Doc tests

Status: built, for acoliver/andlang#19 ("Cover unit/integration/doc
tests"). Checked by `tests/cli` section 22. Generated documentation
(`andlang doc`) is a separate step, not yet built.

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
  are `andlang`, `no_run`, `should_panic` and `ignore`. Any other word
  means the block is not Andlang, and it is not a test.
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
| `ignore` | reports it as ignored |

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
- `andlang test --doc` runs only the doc tests.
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
- a block with no closing fence is an error naming its line.

Three negative controls each fail their checks: string literals not
skipped (four checks), block comments not followed (four), and columns not
shifted past the comment marker (one).

## Limits

- **Backtick fences only.** `~~~` fences and indented code blocks are not
  read.
- **One program per block.** Rust 2024 joins doc tests into one program to
  build them faster. Here each block is a build of its own, and the store
  makes a repeat run cheap.
- **No `compile_fail`.** Checking that a block fails for the right reason
  needs the expected error, which there is no syntax for yet.
- **Executable packages** have no doc tests, as in Rust.
