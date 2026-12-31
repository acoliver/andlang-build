# Formatting, metrics and lint behind the dispatcher

Status: `fmt` for packages and `metrics` are built (`pkgs/build/src/metrics.and`,
`tests/cli` section 19), and so is `lint` (`pkgs/build/src/lint.and`,
`scripts/install-lint.sh`, `tests/cli` section 20). For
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
andlang lint [DIR] [-p NAME]... [--workspace] [--json | --sarif] [--fix] [--changed]
andlang lint --test | --update-snapshots
```

- **The files** of a selected package are its code: `src/**/*.and`, and
  each example, integration test and benchmark, `SUB/NAME.and` or
  everything under `SUB/NAME/` in `examples/`, `tests/` and `benches/`,
  as `cargo fmt` and `cargo clippy --all-targets` cover every target.
  `fmt`, `metrics`, `lint` and `lint --changed` all use this list.
  `doc` and the doc tests read `src/` only, since only a library's
  public items are documented.
- **`fmt`** with no file, in a package, runs the compiler's own formatter
  on those files; `--check` lists the files it would change and exits 1.
  With files named it is the compiler's `fmt`, unchanged.
- **`metrics`** measures every function in those files and compares the
  results with the budgets in `andlang-lint.toml`.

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

## Lint

The first route #23 asks for: stock `ast-grep` with
`grammar/tree-sitter-andlang`, compiled as a trusted parser.

### Installing it

`scripts/install.sh` needs only a C compiler. It keeps an existing lint
installation without updating the parser or rules. To add lint or update
it after a grammar or rule change, run `scripts/install-lint.sh PREFIX`:

| File | What |
|---|---|
| `lib/andlang/lint/parser.so` | the parser, generated by the tree-sitter CLI that the grammar's `package-lock.json` pins (0.25.10), from the grammar of the pinned compiler, and compiled with the system C compiler |
| `lib/andlang/lint/rules/` | the reviewed rules, from `lint/rules` |
| `lib/andlang/lint/rule-tests/` | their fixtures and recorded rewrites |
| `lib/andlang/lint/VERSION` | the compiler revision, a digest of the grammar sources, the generator version, and the oldest ast-grep it is tested with |

Generating the parser needs Node.js and npm, which nothing else does. That
is why this is a separate step. ast-grep is not installed: `lint` finds it
on `PATH`, and needs version 0.40 or later. Tests run with 0.40.5.

### What it reads

`lint` writes its own ast-grep configuration for each run, naming the
installed parser and these rule directories:

- the shipped rules;
- `lint-rules/` beside the workspace's root manifest and beside each
  selected member's, with test fixtures in `lint-tests/`.

A checkout's own `sgconfig.yml` is never read, so a checkout cannot make
ast-grep load a native library. A repository's rules are YAML: they need
no recompilation and cannot run code. Rule ids starting with `andlang.`
belong to the shipped rules, and an id used twice is an error.

### The shipped rules

| Id | Finds | Fix |
|---|---|---|
| `andlang.compare-to-true` | `x == true` | `x` |
| `andlang.compare-to-false` | `x == false` | `!(x)` |
| `andlang.if-true-else-false` | `if c { true } else { false }` | `c` |

Each rule has positive and negative fixtures, including matches that only
look right inside a comment or a string, and a recorded rewrite for each
positive one.

### Output

```
src/main.and:4:31: warning[andlang.compare-to-true]: `== true` restates the condition
    A `bool` is already the condition; the comparison adds nothing.
lint       1 findings in 1 files
```

- **Columns count characters**, as the compiler's diagnostics do.
- **`--json`** (version 1) gives each finding's rule, severity, file,
  start and end, exact byte offsets, message, note and fix.
- **`--sarif`** gives SARIF 2.1.0, with `columnKind` `unicodeCodePoints`
  and the byte offset and length of each region.

The exit status is 0 with no warnings or errors, 1 with one or more, and
2 when lint could not run. Lint could not run when:

- the parser is not installed;
- ast-grep is missing or older than 0.40;
- ast-grep stops on a signal or prints something other than its report.
  The error says what it wrote to standard error, and nothing is claimed
  checked.

### Rule levels

`andlang-lint.toml` also takes a `[lint.rules]` table, which turns a rule
off or changes its severity, for shipped and repository rules alike:

```toml
[lint.rules]
"andlang.compare-to-true" = "off"
"andlang.compare-to-false" = "error"
```

- **Levels:** `off`, `hint`, `info`, `warning` and `error`. A finding
  fails the run at `warning` or `error`, as before.
- **Scope:** the root's file applies to every member, and a member's own
  file overrides it rule by rule.
- **`off`** drops the rule's findings before `--fix`, so a rule turned off
  changes nothing, and before `--json` and `--sarif`.
- **A misspelled rule or level is an error** naming the file. An entry
  that silently matched nothing would leave a rule on that was meant to be
  off.

`andlang metrics` reads the same file and passes over `[lint]`.

### Suppressions

`// ast-grep-ignore: RULE` covers the next line and only the rule it
names. A suppression that matches nothing is reported as a `hint`, which
does not fail the run.

### Fixes

`--fix` applies the fixes ast-grep proposes, file by file, in the build
tool rather than in ast-grep. A file's fixes are refused, and the file
left as it was, when:

- **it is stale:** its bytes changed after the scan read them, or a fixed
  range no longer holds what was matched;
- **two fixes overlap,** such as the inner and outer comparison of
  `(a == true) == true`; both are named.

Each file is written atomically. The shipped fixes give code that checks,
and a second `--fix` finds nothing to do. Section 20 shows both.

### Rule tests

`lint --test` runs `ast-grep test` over the shipped rules' fixtures and the
repository's. A rule whose output changes fails its recorded rewrite,
which is how a changed rule shows up. `lint --update-snapshots` records the
repository's rewrites, never the shipped ones. ast-grep colors this
output whether or not it goes to a terminal.

### Changed code

`lint --changed` checks only the sources git reports as differing from
`HEAD`, or new and not ignored, with the ast-grep rules. Each looks at one
file, so the findings for those files are the full run's findings. The
rules over checked facts, below, read a whole program, so they run on
every selected program with `--changed` too: changing one file can give
a finding in a file that did not change.

The driver asks Git for NUL-separated names with `git diff --name-only
-z --relative HEAD` and `git ls-files --others --exclude-standard -z`.
Git then leaves names unquoted, including names with tabs or non-ASCII
characters. The driver keeps only names on the full run's source list.
A deletion drops out, a rename is checked at its destination, and an
invalid target gives the same error as a full run. See `tests/cli`
section 20 and the Windows workflow.

## Kept results

Both commands read one source file at a time, so each file's result is
kept in the shared build store (`store.md`) as an action with one output,
and a repeat run reads it back instead of parsing or scanning again.

| | Key | Applied afterwards |
|---|---|---|
| metrics | andlang-build's digest, the compiler's digest (its parser reads the file), a schema number, the file's digest | budgets and `allow` entries |
| lint | andlang-build's, ast-grep's and the parser's digests, ast-grep's `--version`, a digest of every file in the rule directories, the file's path and digest | rule levels |

- **The path is in the lint key** because an ast-grep rule can choose files
  by path (`files`, `ignores`). Metrics do not depend on the path, so
  worktrees share them.
- **ast-grep's `--version`** is in the key besides its digest, since an
  `ast-grep` installed by npm can be a small launcher whose bytes stay the
  same when the binary it starts is upgraded.
- **A file that does not parse** is kept as such, with the parser's error
  and the line, so it is reported again without parsing.
- **A file that changed while it was read** is not kept: its digest is
  taken again after the scan or parse, and the result is stored only if it
  is the same.
- **Each run says what it took from the store** on stderr: `lint       N
  files: K from the store, S scanned`, or `metrics    N files: K from the
  store, P parsed`.

On `pkgs/build` (24 files), `andlang metrics` took 3,436 ms with an empty
store and 22 ms on the repeat, with the same output.

`tests/cli` section 20 checks:

- a repeat runs no scan and prints the same;
- an edited file alone is scanned again;
- a change of level, or of budget, takes everything from the store;
- adding a rule scans every file, and removing it brings the earlier
  findings back from the store;
- a file edited during its scan is not kept;
- a file that does not parse is reported again from the store.

Three negative controls each fail their check: the rules left out of the
lint key, findings kept without the second digest, and the file's digest
left out of the metrics key.

## Rules over checked facts

`pkgs/build/src/semantic.and` holds rules that read the compiler's
checked facts (`andlang facts DIR`, version 1) instead of the syntax. For
each definition version 1 gives its kind, name, span and checked type as
display text, and it answers a type query at one byte offset. It says
nothing about what a name refers to, how values move or what code does,
and a type's display text is not its identity. A rule here may use only
what that states for certain.

| Rule | Finds | Level |
|---|---|---|
| `andlang.unit-binding` | a local whose checked type is `()`, such as `const r = log()` where `log` returns nothing | warning |

`()` carries no information however it was inferred, so this rule cannot
be misled by inference. A rule that looked like a better first choice,
a cast to the type a value already has, was rejected: in `const v = 1`
then `v as i64`, the cast makes `v` an `i64`, and removing it would change
the program. Version 1 does not say which types were inferred.

How it runs:

- **Once per selected program.** `facts` covers every function of a
  program package except `@test` functions. For a library it covers only
  what a program reaches, and it labels a dependency's modules `u1`,
  `u2`, with no package name. So libraries, and programs with a Cargo
  provider (which `facts` is not given), are not checked, and lint says
  which: `lint       andlang.unit-binding did not check flib (a library)`.
  A program that does not type-check is named the same way, with the
  compiler's first error.
- **Kept per program.** The key holds andlang-build's identity, the
  compiler, std and runtime identity, the rule ids, and every package's
  name, manifest digest and source files with their digests. Any edit in
  the program or its path dependencies checks it again. The facts text is
  stored only if the inputs are the same after the compiler read them.
  stderr says `lint       facts of N programs: K from the store, C checked`.
- **Levels** in `andlang-lint.toml` apply as to the shipped rules.

`tests/cli` section 20 builds a program of two files. `main.and` binds
`const r = log()` and `util.and` defines `log`. While `log` returns `i32`
there is no finding, and a repeat takes the facts from the store.
Changing only `util.and` so that `log` returns nothing gives
`src/main.and:4:11: warning[andlang.unit-binding]` in the unchanged
`main.and`, with `--changed` too. Turning the rule off removes it,
restoring `util.and` takes the first result from the store, and a library
is named as not checked.

## Not yet

- More rules over checked facts, as `facts` gains what a name refers
  to, moves and effects.
- Libraries, until `facts` covers a library's own functions.
