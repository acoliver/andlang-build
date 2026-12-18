# Documentation pages

Status: built, for acoliver/andlang#19 (`doc`). Checked by `tests/cli`
section 22b. `pkgs/build/src/docs.and` makes the page, and
`cmd/andlang-build/src/main.and` (`doc_command`) runs it.

```
andlang doc [DIR] [-p NAME]... [--workspace]
```

`andlang doc` writes one HTML page for each selected library, at
`target/andl/doc/NAME/index.html`, and says how many items it shows:

```
doc        calc: 3 items in /path/to/calc/target/andl/doc/calc/index.html
```

A program has no public items, so it is named and skipped. If nothing
selected is a library, `doc` fails with status 2.

## What the page holds

- **The library.** Its name and version from `andlang.toml`, and the `//!`
  comment at the top of `src/lib.and`.
- **One section per source file** with public items, `src/lib.and` first,
  then the others in path order. A module's own `//!` comment opens its
  section.
- **Each public item:** functions, structs, enums, traits, constants and
  type aliases. Each shows its signature as written in the source, without
  the body, and the `///` comment above it. `@test` functions are left
  out.
- **Members.** A struct lists its public fields, and says when some are
  private. An enum lists its variants and a trait its methods, each with
  its own doc comment.
- **Methods.** An `impl` block appears when it has public methods; an
  `impl` of a trait shows all of its methods. Private methods are left out.
- **Contents** at the top link to every section and item. Item anchors are
  `KIND.NAME`, prefixed by the module for files other than `src/lib.and`
  (`shapes.struct.Point`).

## How it reads the source

As for metrics and doc tests, the compiler's own parser reads each file
(`andlang parse FILE`). Its dump says which items are `pub`, what kind
each is, where its name is and, for a function, where its signature ends.
The page copies the signature from the source at those byte ranges, so it
reads as written, generic parameters and attributes on the same line
included. No second parser is involved and no type checking is needed, so
a library documents without building. A file that does not parse stops
`doc` with status 1, naming the file and the byte; `andlang check` gives
the full error.

Doc comments are found as `cargo_export.and` finds them for the Cargo
façade: the run of `///` lines directly above the item. A `///` inside a
function body, a string or a block comment is not above an item, so it
is not documentation.

## Markdown

Doc comments are Markdown ([lex.comment]). The page supports the parts
the repository's own comments use:

- paragraphs, headings (`#` is one level below the item's heading),
  bulleted and numbered lists, and continuation lines of a list item;
- fenced code blocks. An Andlang block leaves out the hidden lines `#`
  and `# CODE`, which `andlang test` compiles and the reader does not
  need. A block in another language, such as `text`, is shown as written;
- inline code, `**strong**`, `*emphasis*` and links.

Everything else is shown as text. All text is HTML-escaped, so `<script>`
in a comment is shown, not run. A link is made only for `https://`,
`http://`, an in-page `#anchor` or a relative path with no scheme; a
`javascript:` or other link stays text.

## Reproducible output

The page names no path outside the package, has no date and uses a fixed,
inline style sheet, so the same sources give the same bytes. `tests/cli`
section 22b builds it twice and compares.

## What the tests show

`tests/cli` section 22b uses the doc-test fixture,
`tests/cli/fixtures/doctests`:

- the page has the crate docs, each public function's signature as
  written (`pub fn twice(x: i32) -> i32`) with its doc comment, and a
  contents link per item;
- an Andlang code block leaves out its hidden line; a `text` block stays;
  the fixture's fenced blocks inside a string, a block comment and a
  function body do not appear;
- a second run writes the same bytes, and the page names no path on the
  machine;
- `<script>` in a doc comment is escaped, a web link is made and a
  `javascript:` link stays text;
- a module with a struct (one public field, one private), an enum, an
  `impl` with a public and a private method, and a private function shows
  the public parts with their docs, says some fields are private, and
  shows none of the private items;
- `doc` on a program names it as not documented and fails with status 2.

## Limits

- **No links between items.** A type named in a signature is not a link
  to its entry. That needs to know what a name refers to, which the
  compiler does not report yet (acoliver/andlang#106).
- **No re-exports.** An item is shown in the file that declares it.
- **One page per library.** Dependencies are not documented with it; run
  `doc` in each.
- **Signatures from the source.** A function whose signature spans
  several lines is shown as written, with its line breaks.
