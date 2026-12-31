# Package archives

Status: built (`pkgs/build/src/package.and`, `tests/cli` section 18). For
acoliver/andlang#19 C: "Provide package creation, inspection and
verification. Validate file lists, license inclusion, normalized
manifests, reproducibility and extraction safety. Keep credentials out of
archives, traces and lockfiles."

```
andlang package [DIR] [-p NAME] [--list] [--no-verify] [--no-license]
andlang package inspect FILE.tar
andlang package verify FILE.tar [--no-license]
```

`andlang package` writes `target/andl/package/NAME-VERSION.tar` and prints
its path and SHA-256. There is no registry to publish to (#19 C defers
it); the archive is what one would receive. Publishing to Cargo is #22.

## What goes in

Only what a build needs and the notices that travel with code, so a
credential, an editor's backup or a build output cannot be swept in:

| File | Why |
|---|---|
| `andlang.toml`, normalized (below) | the manifest |
| `src/**/*.and` | the sources |
| `README*`, `LICENSE*`, `LICENCE*`, `COPYING*`, `NOTICE*` at the top | what a reader and the law need |

Everything else is left out; `--list` prints what goes in and what is
left out. A symbolic link or other non-regular file among the sources is
refused, since an archive holds regular files only. A package with no
license file is refused unless `--no-license` says that is intended.

Paths in an archive are printable ASCII, without a backslash: a source
file with any other name is refused when packaging, and an entry with one
when reading. The bootstrap standard library cannot yet turn arbitrary
bytes into text, and refusing is safer than guessing an encoding.

Every entry is `NAME-VERSION/PATH`. The archive is an uncompressed POSIX
ustar file with entries sorted by path, mode 0644, owner and group 0,
empty owner names and a modification time of 0, so the same package always
makes the same bytes.

## The normalized manifest

The manifest in the archive is rewritten from what it means, so comments,
spacing and key order do not change the archive:

```toml
[package]
name = "tables"
version = "0.1.0"
edition = "2027"
language-version = "v0.2"  # only when the original gives one
kind = ["lib"]          # only when the original gives one

[dependencies]
search = { provider = "cargo", package = "memchr", version = "2", features = ["std"] }
```

- `name`, `version` and `edition` are required.
- `language-version` is optional and independent of `edition`: `v0.1` or
  `v0.2` only, as a string. When present it is kept, in place after
  `edition`; when absent nothing is added. A package that names neither
  keeps the default version the compiler gives it. The build keeps it
  in generated manifests and in the synthetic manifests it writes for
  examples, tests, benchmarks and doc tests, so a program written for
  one version is compiled for that version. The pinned compiler
  (`7d82d188`) has no `language-version` support yet: it does not
  accept the key, and no `language-version` marker is written to a
  std directory. This change only prepares the build to carry the
  key; compiler support is a separate change.
- `[dependencies]` is sorted by alias. A Cargo provider dependency on a
  crates.io package keeps `provider`, `package`, `version`, `features` and
  `import`, in that order.
- A `path` dependency, Andlang or Cargo, is refused, naming it: it would
  point outside the archive. Git dependencies do not exist yet.
- `[workspace]` is dropped: a workspace is about the directory the
  package came from, not the package.
- Any other table or key is refused, as the compiler would refuse it.

## Verification

`package verify FILE` reads an archive someone may have sent, and
`package` runs it on the archive it just wrote unless `--no-verify`:

1. **Safe to extract.** Every entry is a regular file (type `0`) under one
   `NAME-VERSION/` directory. Absolute paths, `..` components, empty
   components, control characters, duplicates, links, devices, a bad
   header checksum, a truncated entry and data after the end are refused,
   each naming the entry. Nothing is written outside a fresh temporary
   directory.
2. **Its file list** is what `package` would put in, and includes a
   license file (unless `--no-license`).
3. **Its manifest is normalized**: normalizing it again changes nothing.
4. **Reproducible**: packaging the extracted directory again gives the
   same bytes.
5. **It checks**: the extracted package is type-checked with `andlang
   check`, through the store.

Unit tests in `pkgs/build/test` cover the normalization, the path rules,
and hand-made hostile archives: `..`, absolute paths, symbolic and hard
links, devices, two top directories, a duplicate, a bad checksum, a cut,
data after the end, and a long path split into prefix and name. `tests/cli`
section 18 runs the commands through the installed dispatcher. The system
`tar` lists and extracts what `package` writes, and makes an archive with a
file `package` leaves out, which `verify` refuses.

`package inspect FILE` prints each entry's size and SHA-256 and the
archive's own, after the same safety checks, without extracting.

## Credentials

Archives take only the files above. Lockfiles hold package directories
relative to the root and nothing else (`workspaces.md`). Traces record the
variables the C tools read (`CC_KEYED` in `build-v0.md`), which are
paths and flags. None of them reads a token or a netrc file, and nothing
here sends anything over a network.
