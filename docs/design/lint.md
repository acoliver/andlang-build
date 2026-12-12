# Formatting, metrics and lint behind the dispatcher

Status: `fmt` for packages and `metrics` are built (`pkgs/build/src/metrics.and`,
`tests/cli` section 19); `lint` is designed below and comes next. For
acoliver/andlang#23: "Optional lint, complexity and project-defined checks
behind the thin CLI."

None of this is on the build path. `build`, `check`, `test` and `run` never
start a formatter, a metrics pass or an analyzer, and a minimal
installation without `ast-grep` builds as before. Security and soundness
checks stay mandatory in the compiler.

## Commands

```
andlang fmt [--check] [-p NAME]... [--workspace]
andlang metrics [DIR] [-p NAME]... [--workspace] [--json] [--against REPORT.json]
andlang lint ...                     (next; see "Lint" below)
```

- **`fmt`** with no file, in a package, runs the compiler's own formatter
  on every `src/**/*.and` of the selected packages; `--check` lists the
  files it would change and exits 1. With files named it is the
  compiler's `fmt`, unchanged.
- **`metrics`** measures every function of the selected packages and
  compares the results with the budgets in `andlang-lint.toml`.

## Complexity: the route

#23 asks to choose between extending Mozilla rust-code-analysis and "a
small Andlang visitor over the existing grammar or frontend". The visitor
is chosen. The compiler already prints the syntax tree it parsed, as
written, before any lowering (`andlang parse FILE`: one node per line,
indented by depth, with byte ranges). `metrics` reads that dump, so it
needs no parser of its own and no Rust:

| | rust-code-analysis | visitor over `andlang parse` |
|---|---|---|
| Parser | a tree-sitter grammar compiled into a Rust fork | the compiler's own |
| Agrees with the compiler | only as far as the grammars agree | always: the same parse |
| Packaging | a Rust program and its crates | nothing new |
| Latency | a separate process per run | one `parse` per file |
| Coverage | its metrics, mapped onto Andlang's nodes | exactly the metrics below |

## The metrics

Per function, including methods (named `Type.method`) and `@test`
functions. A file that does not parse cannot be measured, and is reported
with the compiler's error.

| Metric | Counts |
|---|---|
| `cyclomatic` | 1, plus one for each `if` (an `else if` is an `if`), `while`, `for`, match arm after the first, match guard, `&&`, `\|\|` and `?` |
| `cognitive` | SonarSource's cognitive complexity, below |
| `nesting` | the deepest nesting of `if`, `match`, `for`, `while` and `loop` in the function |
| `length` | lines from the signature to the closing brace |
| `params` | parameters, not counting `self` |

Cognitive complexity adds:

- 1, plus the current nesting level, for each `if`, `match`, `for`,
  `while` and `loop`; their bodies are one level deeper;
- 1 for each `else if` and `else`, with no nesting bonus;
- 1 for each match guard, a condition hidden in a pattern;
- 1 for each run of like boolean operators: `a && b && c` is 1, `a && b
  || c` is 2;
- 1 for each `break` or `continue` to a label.

Decisions on the cases #23 names:

- **Match guards** count in both metrics.
- **Short-circuit operators** count once each in `cyclomatic`, and once
  per run in `cognitive`.
- **Error propagation** (`?`) is a branch, so it counts in `cyclomatic`.
  It does not make code harder to follow, so it does not count in
  `cognitive`.
- **Closures** do not parse yet. When they do, they count toward the
  function they are written in, one level deeper.
- **Generated code** is measured only when its package is selected. A
  generated package (`generated.md`) is a package of its own, and is not
  among a program's sources.

The scored examples are `tests/cli/fixtures/metrics`. Each function there
has its expected scores in a comment, and section 19 checks the output
against them.

## Budgets and suppressions

`andlang-lint.toml`, beside the workspace's root manifest, beside a
member's, or both. The compiler rejects tables it does not know, so this
cannot live in `andlang.toml`. A member's file overrides the root's budget
by budget, and its `allow` entries are added to the root's.

```toml
[metrics]
cyclomatic = 10
cognitive = 15
nesting = 4
length = 60
params = 5
allow = [
    { function = "Parser.statement", metrics = ["cyclomatic"], reason = "one arm per statement kind" },
]
```

- **A budget left out** is not checked.
- **An `allow` entry** needs a `function` and a non-empty `reason`. It
  covers the listed `metrics`, or all of them when there is no list.
- **A stale `allow` entry**, one matching no function, is reported, so a
  suppression does not outlive its code.
- **Unknown keys** are errors, naming the file.

Exit status: 0 within budget, 1 when an unsuppressed function exceeds one,
and 2 for a usage or configuration error.

`--json` prints the full report (`version` 1). `--against REPORT.json`
compares with an earlier report and lists the functions that are new,
removed, or changed, with each metric's change.

Metrics never compile anything. A budget-only edit reads the same sources
and produces no C, object or Rust code.

## Lint (next)

The first route #23 asks for: stock `ast-grep` with
`grammar/tree-sitter-andlang`, compiled as a trusted parser.

- **The parser** is generated and compiled when the toolchain is
  installed, from the compiler's pinned grammar. It is never taken from a
  checkout.
- **Rules:** reviewed syntax rules ship with the toolchain. A repository
  adds declarative YAML rules, with positive, negative and rewrite
  fixtures, and these need no recompilation. Native plugins in a checkout
  are never loaded.
- **Missing `ast-grep`:** `andlang lint` says how to install it and exits
  2. Nothing else changes.
- **Output:** stable rule IDs, severities, UTF-8-correct ranges, JSON and
  SARIF, fixes refused when stale or overlapping, and a store key
  independent of object and link keys.

## Not yet

- Caching per-file measurements in the store (#20). The key would be the
  compiler, the file's digest and the metrics schema. Budgets would stay
  out of it.
- Semantic rules over the compiler's resolved types, moves and effects,
  as those facts become available to tools.
