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

`ROOT/bin/NAME`, or `ROOT/bin/NAME.exe` on Windows, where `ROOT` is, first
found:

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
3. Replace the record with a version 2 record that describes the previous
   programs and the one about to be installed. It includes the device and
   file numbers of the old and staged programs. The two files have different
   identities even when they contain the same bytes.
4. If replacing a program, keep a hard link to the old one in `ROOT/bin`.
   For a symbolic link, move the link itself aside instead. Rename the
   staged program to `NAME`, then publish the ordinary version 1 record.
   If the last rename fails, restore the old program or remove the new one
   if there was none before.

Writers hold an exclusive lock on `ROOT/.andlang-installs.lock` from
reading the record through publication or rollback, one program at a time.

## Interruption

If the installer stops between renames, `install --list`, `install` and
`uninstall` read the intermediate record. The file number follows the
program across the rename. The reader selects the entry for the file now
at `ROOT/bin/NAME`, without writing anything. The next successful change
writes a version 1 record. Older drivers refuse version 2.

Retry the install or uninstall normally, without `--force`. Both commands
still compare the program with the digest saved before the rename. A file
edited in place fails that check. A different file or a symbolic link does
not acquire the new program's entry.

`uninstall` stages the record and keeps the same backup before removing
an installed program. If the record is still at version 2, uninstall first
writes the selected entries as version 1. A retry after removal drops the stale
entry. If restoring the old program fails, the diagnostic gives the path
to the backup. A killed process can leave temporary files or a backup in
`ROOT/bin`. Neither command uses these leftovers or the old fixed
`.andlang-installs.json.tmp` to establish ownership. This covers process
interruption, not loss of power or a prefix moved to another filesystem.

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
