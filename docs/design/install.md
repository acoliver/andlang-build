# install and uninstall

Status: built (`pkgs/build/src/install.and`, `tests/cli` section 16). For
acoliver/andlang#19, whose table asks that install, uninstall and clean
"respect configurable prefix, collisions and ownership", and that
"cleaning one workspace leaves other projects and leased products usable".

```
andlang install [DIR] [-p NAME]... [--workspace] [--debug] [--root ROOT] [--force]
andlang install --list [--root ROOT]
andlang uninstall NAME... [--root ROOT]
```

## Where programs go

`ROOT/bin/NAME`, where `ROOT` is, first found:

1. `--root ROOT`;
2. `ANDLANG_INSTALL_ROOT`;
3. `~/.andlang`.

As with Cargo's `~/.cargo/bin`, the user puts `ROOT/bin` on `PATH`; the
command says so when it is not there. A relative root is made absolute
against the working directory.

## What install does

For each selected program, as `build` selects them (libraries are skipped
with a note, and a selection with no program is an error):

1. Build it, release unless `--debug`, through the store as usual.
2. Copy the program into `ROOT/bin` under a temporary name, then rename it
   to `NAME`. A copy, not a link into the store or the worktree, so
   `clean`, collection and editing the source leave it working.
3. Record it in `ROOT/.andlang-installs.json`.

Everything from reading the record to writing it holds an exclusive lock
on `ROOT/.andlang-installs.lock`, so two installs into one root do not lose
each other's entries.

## Ownership and collisions

The record is how install knows what it put there:

```json
{"version": 1, "programs": {"hello": {"source": "/src/hello", "digest": "…", "profile": "release"}}}
```

| `ROOT/bin/NAME` is | install | uninstall |
|---|---|---|
| absent | installs | drops a stale entry, or says it is not installed |
| recorded, from this package's directory, unchanged | replaces it | removes it |
| recorded, from another package's directory | refused, naming both; `--force` replaces | removes it |
| not recorded: someone else's file | refused; `--force` replaces and records it | refused: not installed by andlang |
| recorded, but changed since (digest differs) | refused; `--force` replaces | refused: it was changed after install; nothing removed |

A file this tool did not write, or no longer matches what it wrote, is
never overwritten or removed without `--force`, and uninstall has no
`--force`: such a file is the user's to remove.

## Not done

- Installing from Git or a registry: there are no such dependencies yet.
- `--dsym` bundles beside installed programs.
- A setting in `config.toml` for the root.
