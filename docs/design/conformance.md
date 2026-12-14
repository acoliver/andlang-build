# CLI conformance records

Status: built, for the "CLI conformance on each PR" layer of
acoliver/andlang#24: "Convert #19's command matrix into table-driven
black-box fixtures. For each record inputs, expected selected packages and
actions, diagnostics/status, output files, allowed mutations and offline
behavior."

`tests/conformance/cases.json` holds the records, and `tests/conformance`
runs them against an installed toolchain (`scripts/conformance.sh`, in
both CI jobs). `tests/cli` stays: it checks things a record cannot say,
such as two commands agreeing byte for byte, timing, or a kill midway.

## A record

```json
{
  "name": "build --workspace builds the members that have programs",
  "row": "Workspace members, defaults, excludes, inheritance, -p, --workspace",
  "fixture": "ws",
  "before": [["build", "-p", "app"]],
  "cwd": ".",
  "args": ["build", "--workspace"],
  "status": 0,
  "stdout": [],
  "stderr": ["skip       util: a library has no program to build"],
  "absent": [],
  "records": {"app (debug)": "emit-c hit, cc-compile hit, link hit",
              "tools/fmt (debug)": "emit-c built, cc-compile built, link built"},
  "changes": ["andlang.lock", "**/target/**"],
  "changed": ["tools/fmt/target/andl/debug/fmt"]
}
```

| Field | Meaning |
|---|---|
| `row` | the row of #19's command matrix the record belongs to |
| `fixture` | a directory under `tests/cli/fixtures` or `tests/conformance/fixtures`, copied fresh for the record; empty for an empty directory named `tree` |
| `before`, `before_cwd` | commands run first, in `before_cwd` (the copy's root by default), which must succeed and are not checked |
| `cwd`, `args` | where `andlang` runs, relative to the copy, and its arguments |
| `status` | the exit status |
| `stdout`, `stderr`, `absent` | text each stream must contain, and text neither may contain |
| `stdout_is` | if present, the whole of standard output |
| `records` | the build records the command wrote, as `MEMBER (PROFILE)`, and for each the outcome of each kind of action. These are the packages it selected and the actions it ran: a package it did not select writes no record |
| `changes` | globs for the paths the command may add, change or remove. Anything else that changes fails the record |
| `changed` | paths that must change |
| `files` | for a path, text it must contain after the command, such as a comment an edit must keep |

In text and arguments, `{TREE}` stands for the copy's real path and
`{STORE}` for the store's.

## What every record gets

- **A fresh copy of its fixture,** and a store of its own, so outcomes
  do not depend on order.
- **A private `HOME`,** so no user setting or default store is read.
- **No network:** `http_proxy`, `https_proxy`, `HTTP_PROXY`, `HTTPS_PROXY`
  and `ALL_PROXY` point at a closed port, Cargo is told it is offline, and
  Git may not prompt. A command that reaches for the network fails the
  record.
- **`PATH`** is `/usr/bin:/bin` and the installed `bin`.

## How an outcome is summarized

For each kind of action in a record (`emit-c`, `cc-compile`, `link`,
`cargo`), the outcome is the one all of its actions had, or `mixed`. The
summary lists kinds in the order the build ran them.

A record names its build records by directory: `.` for the package
itself, `app` for a member, and `target/andl/examples/show` for an
example, a test or a doc test, which are packages generated inside the
package's own `target`.

## The records today

41 records over seven rows of #19's matrix: `new`, `init`, `add` and
`remove`; workspace selection; `build`, `check` and `run`; `test`, `bench`
and doc tests; `tree`, `why` and `metadata`; and `install`, `uninstall`
and `clean`. They pass on macOS and Linux. Two breaks in the tool each fail
the one record aimed at them: `clean -p` that cleans every member, and
`run` that loses the program's exit status.

Writing them found two faults, fixed with them:

- **`why` of a misspelled name exited 1,** the status for "nothing
  depends on it", so a typo read as an answer. It now exits 2 and says
  no package has that name. A member outside the selection still exits 1,
  and says `--workspace` selects it.
- **`uninstall` of a program into a root where nothing was installed
  created the root,** its `bin` and a lock file before saying the program
  was not installed. It now changes nothing.

## The Cargo-equivalence table

`cargo-matrix.md` maps each Cargo use case to its Andlang command, with
its status, where it is tested and how it differs. Before the records
run, `scripts/conformance.sh` runs `conformance --matrix ROOT CASES`,
which fails if the table:

- has a row without five cells or with an unknown status;
- has a row that is done or partial but names no test, or a row that is
  not done but says neither what is missing nor why;
- names a suite that is not a script or a workflow, or a section its
  suite does not print;
- has a row citing `conformance` that names no command a record runs;
- leaves a command the records run uncited.

Three negative controls fail it: a section that does not exist, the
`tree` row no longer citing the records, and an unknown status.

The same step checks the results index, `docs/results/README.md`: every
results file must be listed, every link and script it names must exist,
and every platform cell of its workload table must start with one of its
statuses. Four negative controls fail it: an unlisted results file, a
broken link, an unknown status and a script that does not exist.

## Not in records yet

- **Rows that need a network or a registry:** Git dependencies, `fetch`,
  `update`, `vendor` and `publish` do not exist yet.
- **Cargo rows,** which need Cargo installed, stay in `tests/cargo`.
- **Lint, format and metrics** stay in `tests/cli` section 20, since they
  need tools that are installed separately.
