# A native registry: deferred

Status: not built, by design for now. For acoliver/andlang#19 C: "Defer a
native registry and range solving until needed. Record the eventual work
for search, version selection, alternate registries, credentials,
publishing, ownership and yanking. Evaluate established solver algorithms
then." This file is that record. Publishing Andlang libraries to Cargo is
#22 and does not wait for it (`cargo-export.md`).

## Why it waits

Every dependency today is a path dependency (`workspaces.md`), so the graph
follows from the manifests and needs no solver. The compiler's manifest
reader refuses anything else ("git dependencies are not supported by the
core profile"), and andlang-build reads manifests as the compiler does, so
a registry dependency cannot be written until the compiler accepts one.
Git dependencies (#19 C1) come first: they need fetching, revisions,
integrity and offline operation, which a registry needs too, without
needing an index, versions or a solver.

## What exists that a registry would build on

- **Archives.** `andlang package` writes a deterministic tar of the
  normalized manifest, the sources and the notices, and `package verify`
  checks one, including extraction safety (`package.md`). That is the
  unit a registry would store.
- **Credentials.** Archives, traces and lockfiles never hold credentials
  (`package.md`, "Credentials"). A registry token would follow the same
  rule.
- **The lock.** `andlang.lock` records the resolved graph, each package
  with its name and `source = "path"`, and the digest of each Cargo
  package's lock (`workspaces.md`). A registry entry would add another
  source, a version and a checksum, as Cargo's lock does.
- **The store.** Downloaded archives would be blobs, keyed by their
  digest and shared by every checkout, like everything else the store
  holds (`store.md`).
- **Offline modes.** `--locked`, `--frozen` and `--offline` exist, with
  `CARGO_NET_OFFLINE` honoured for Cargo providers (`cargo-matrix.md`).

## The eventual work

| Part | What it needs | Open questions |
|---|---|---|
| Index | A format listing each package's versions, dependencies, checksums and yanked state; fetched whole or by package, as Cargo's sparse protocol does | One file per package, or per version? Signed? |
| Search | `andlang search` over the index | Server side or client side |
| Version selection | Ranges in manifests (caret by default, as Cargo), a solver, and a lock that pins the result | See "Solvers" below |
| Alternate registries | Named registries in the user's configuration, a `registry = "name"` key on a dependency, and the lock naming the registry of each package | How a mirror is told apart from another registry |
| Credentials | A token per registry, kept in the user's configuration or a credential helper, never in a manifest, lock, trace or archive | Whether to reuse Cargo's credential-provider protocol |
| Publishing | `andlang publish`: package, verify, upload; refuse path dependencies without a version; a dry run that does everything but upload | Whether the registry rebuilds the archive to check it |
| Ownership | Owners per package, adding and removing them, and teams | Left to the registry service |
| Yanking | Marking a version yanked: the solver never picks it for a new lock, and an existing lock that names it still builds | Whether a yank needs a reason |
| Fetch, update, vendor | Shared with Git dependencies: download into the store, update one package or all, copy the resolved sources into a directory | Covered by #19 C3 |
| Tests | A local registry in a temporary directory, as `tests/cargo` 15b uses for Cargo: publish, resolve, yank, tampered archive, unreachable index, offline | |

## Solvers

To be evaluated once ranges exist, against the graphs `tests/graphs`
generates and against real ones:

- **PubGrub** (Dart's pub, and Rust's `pubgrub` crate): complete, and its
  failure messages explain the conflict as a chain of facts, which fits
  #19 C2's "explain conflicts with dependency paths".
- **Cargo's resolver**: backtracking, with at most one version of a
  crate per semver-compatible range in a graph. Matching its rules would let `cargo-export.md`'s
  crates and native packages agree on what "compatible" means.
- **A SAT or ASP solver** (as some Linux package managers use): general,
  but an external engine, and the hardest to explain to a user.

The choice should keep the lock as the record of the result, so that a
build with a lock never runs the solver, and with `--locked` refuses to.

## What would start this

A second consumer that cannot use a path or Git dependency: a library
published for others to depend on by version. Until then, sharing is by
path, by Git once the compiler accepts it, and by `package --for cargo`
for Rust consumers.
