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
2. Write the program under a fresh name in `ROOT/bin` and the updated
   record under a fresh name in `ROOT`. Sync and close both files. The
   program is a copy, so `clean`, collection and edits to the source
   leave it working.
3. If replacing a program, keep a hard link to the old one in `ROOT/bin`.
   For a symbolic link, move the link itself aside instead. Rename the
   new program to `NAME`, then rename the new record to
   `ROOT/.andlang-installs.json`. If the second rename fails, restore the
   old program or remove the new one if there was none before.

`uninstall` stages the record and keeps the same backup before removing
an installed program. If `bin` cannot make the backup, replacement and
removal fail before changing the program. Neither command uses or removes
an old `.andlang-installs.json.tmp`.

Writers hold an exclusive lock on `ROOT/.andlang-installs.lock` from
reading the record through publication or rollback, one program at a time.
The two names cannot change atomically. A process killed between updates
can leave them out of sync. If restoring the old program also fails, the
diagnostic gives the path to the backup.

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
