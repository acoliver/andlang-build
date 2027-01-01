# Workspaces and package selection

Part B of acoliver/andlang#19. The code is in
`pkgs/build/src/workspace.and` and the tests are in section 4 of `tests/cli`.

## The manifest

A workspace is a directory whose `andlang.toml` has a `[workspace]`
table and nothing else:

```toml
[workspace]
members = ["app", "util", "tools/*"]   # directories; `dir/*` is every
                                       # subdirectory holding andlang.toml
exclude = ["tools/old"]                # optional
default-members = ["app"]              # optional
```

- **Members** are listed in manifest order. A `dir/*` entry expands in byte
  order of the names. The only glob form is a trailing `/*`; anything else
  is an error.
- **Only what is listed.** Cargo also makes every path dependency inside
  the workspace's directory a member, so `--workspace` builds it; here a
  dependency is a member only if `members` lists it. And a graph may hold
  two packages of one name from different directories (`tree -d`), where
  Cargo allows one of a name and version. `tests/compare` section 3 keeps
  both differences true.
- **Errors in the manifest:** an unknown key, a member that does not
  exist, and two members with the same package name are each an error,
  naming the file and the cause.
- **Package kind** is decided as the compiler decides it. A member is a
  library if its `[package] kind` lists no `bin`, or if it gives no `kind`
  and has `src/lib.and` and no `src/main.and`. Anything else is a program.
- **A package at the root.** The root manifest may also have a
  `[package]` table, as in Cargo. That package is the first member, and
  is keyed `.` in the lock and in `tree`. Listing `.` in `members` as well
  adds nothing.

## Finding the workspace

1. Start from the directory given, or the current one. The nearest
   `andlang.toml` at or above it is either a workspace root or a package.
2. From a package, keep going up. A workspace above it that lists it
   makes it a member. One that excludes it leaves it on its own.
3. A workspace above it that does neither is an error, as in Cargo, since
   the package was probably meant to be a member.

## Selecting packages

Most specific first:

1. `-p NAME`, repeatable. Selected in member order. An unknown name lists
   the members.
2. `--workspace`: every member. Combining it with `-p` is an error.
3. The member containing the starting directory, including from `src/`.
   A root package does not count here: where the root manifest is the
   nearest one (the root, or below it in no other member), selection goes
   on to the next rule, as in Cargo.
4. `default-members`, or the root package if there is one and no
   `default-members`.
5. Every member.

Without rule 3's exception, `default-members` could never apply in a
workspace whose root is a package, since the root package contains every
directory below it.

## What each command does with the selection

| Command | Selection |
|---|---|
| `build`, `test`, `check` | Each selected package in member order, stopping at the first failure. A `== NAME` header goes to stderr when more than one package is selected. `test` runs a library's tests and `check` checks a library, as they do for a program. `build` has nothing to build from a library: it prints a `skip` line, and if every selected package is a library it fails with status 2. |
| `run`, `explain` | Exactly one program. Otherwise status 2, listing the programs to choose from with `-p`. |
| `metadata` | Prints JSON on stdout: `version`, `workspace_root` (`null` for a lone package), `members` (`name`, `dir`, `kind`), `selected`, and `packages`: every package reachable from any member, each with `dependencies` (`alias`, `name`, `dir`). |
| `tree` | Each selected package and its dependencies, as a drawn tree. Paths are relative to the workspace root. `util as u` means the line above imports util as `u`. A subtree already shown is marked `(*)`. |
| `tree -i NAME` | Inverted: each package named `NAME` and what depends on it. `fmt (tools/fmt) imports it as u` puts the alias on the dependent. |
| `tree -d` | Each package name provided by more than one directory, inverted, so you can see who pulls in which copy. |
| `clean [--release]` | Removes each selected package's `target/andl`, or only its release outputs, then `target/` if that is left empty. Reports files and bytes removed. On macOS and Linux it keeps `target/andl/managed/runs` while a program started by `andlang cargo run` uses it. `target` may be a link to a directory elsewhere, and its `andl` is then removed there. Where `target/andl` is a link, `clean` removes the link alone, and `clean --release` refuses it. Where `target/andl/release` is a link, `clean --release` removes that link alone. A command that would write through either link refuses it. The shared store is not touched. Another checkout's outputs are separate links to the store's blobs, so they keep working, and the next build is all hits. |
| `why NAME` | Every path from a selected package to a package named `NAME`, one per line (`app -> util -> base`). Exits 1 if there is none. |

Through the dispatcher, `andlang build`, `run` and `test` reach the build
tool from any directory at or below a manifest, and `andlang metadata`,
`tree` and `why` always do. `-p` and `--package` take a value, so their argument is never
mistaken for a file.

## new and init

`new DIR [--lib] [--name NAME]` creates a package that builds, runs and
passes its test as created: `andlang.toml`, `src/main.and` (a greeting and
a test of it) or `src/lib.and`, and `.gitignore` with `/target/`
(`pkgs/build/src/scaffold.and`).

- **Atomic creation:** the files are written into a fresh directory beside
  `DIR`, which is then renamed into place. `DIR` must not exist, and a
  failure leaves nothing behind.
- **`init [DIR]`:** fills in an existing directory. It refuses one that
  has `andlang.toml`, keeps an existing `src/main.and` or `src/lib.and`,
  writes only absent files, and removes what it wrote if a later file
  fails.
- **Package names:** taken from the directory unless `--name` is given.
  Lowercase ASCII letters, digits and `_`, starting with a letter, and
  not a keyword, `std` or `andlang`, since a package is imported by its
  name.
- **Inside a workspace:** a package created below a workspace is reported
  as a member when a `members` entry already covers it. Otherwise the
  command prints how to add it. Editing the workspace manifest is left to
  you, because preserving its formatting needs a TOML editor that does
  not exist yet.
- **Libraries:** `--lib` notes that a library has no program to build or
  run, and that `test` runs its tests.
  When testing a member, only its own entry-module tests run. A library
  it imports is compiled without its tests, including when the member
  imports it under an alias.

## add and remove

`add --path DIR [--rename ALIAS]` and `remove ALIAS` change one
dependency of the one selected package (`-p` at a workspace root).

- **Editing in place:** the manifest is edited, not rewritten
  (`add_key` and `remove_key` in `pkgs/toml`). `add` puts one line after
  the last dependency, with its indentation and line ending, or opens
  `[dependencies]` at the end of the file. `remove` deletes that one
  line. Comments, blank lines, spacing and quoting elsewhere are kept
  byte for byte.
- **Checking each edit:** the edited text must parse to the old manifest
  with exactly that one change. Layouts the line edit does not handle,
  such as a quoted table header, a dotted key or a value over several
  lines, are refused with a message rather than rewritten.
- **The new dependency:** named after its package unless `--rename` is
  given. The name must be importable, and the package cannot depend on
  itself. The path is written relative to the manifest.
- **Rollback:** after writing, the package graph is loaded again. If that
  fails (a cycle, for instance), the original manifest is restored and the
  command exits 2.
- **The lock:** the next build records the change in `andlang.lock`.

## andlang.lock

`build`, `run` and `test` keep `andlang.lock` at the workspace root, or
beside a lone package's manifest, in step with the package graph of the
whole workspace, whatever `-p` selects (`pkgs/build/src/lock.and`):

```toml
# Written by andlang-build: the package graph this workspace resolves to.
# Commit it. It changes only when a manifest changes the graph.
version = 1

[package."tools/fmt"]
name = "fmt"
source = "path"
dependencies = { "base" = "shared/base", "u" = "util" }
```

- **Keys:** packages are keyed by directory relative to the lock and
  sorted, because two directories can provide packages with the same name.
- **Cargo dependencies:** a `provider = "cargo"` dependency is a
  `providers` edge on the declaring package, with its directory and Cargo
  features, and the Cargo package has its own `[cargo."DIR"]` entry holding
  the SHA-256 of its `Cargo.lock`. That digest changes when the Rust graph
  does, so `--locked` refuses a changed `Cargo.lock`, and an ordinary Rust
  edit leaves `andlang.lock` alone. A missing `Cargo.lock` stops the build
  here, saying how to make one ([cargo.md](cargo.md)).
  A package named from crates.io is recorded as `{ package, version,
  features }`; the crates it resolves to are pinned per program in
  `andlang.cargo.lock`, beside that program's manifest.
- **Contents:** no absolute paths and no source digests. Moving or copying
  the checkout, or editing code, leaves the lock unchanged. Only a
  manifest that changes the graph changes it.
- **Not an input:** no action's key holds the lock. A missing or stale
  lock is rewritten with every result a hit, and in a workspace another
  member's new dependency rewrites the lock without rebuilding a program
  that does not reach it (`tests/variants` section 2).
- **Comparison:** by meaning. Comments and spacing do not count.
- **Updating:** when the graph changes, the lock is rewritten atomically
  and the build prints what was added, removed or changed.
- **`--locked`, `--frozen`:** refuse to change the lock. Each lists the
  difference, or the parse error for an unreadable lock, and exits 2.
  `--frozen` will also mean offline once there is anything to fetch.
- **`lock [DIR]`:** brings the lock up to date as a build would, without
  building, and prints the change; `lock --check` only checks it, failing
  as `--locked` does. Given a member's directory, it writes the whole
  workspace's lock at the root. It is for drivers that never write the
  lock themselves, such as another build system asking for single
  actions, and for checking the lock in CI without building.

Git dependencies (§9.5, full profile) will add `source = "git+URL"`,
`rev` and `hash` once the compiler reads them.

## Not yet


- `--exclude`, globs other than a trailing `/*`, and inheriting settings
  from the workspace.
- Git dependencies, `--offline`, `update`, `fetch` and `vendor`.
