# Generated actions

`andlang generate` runs a generator on its own. A root package can also
name the generator as a dependency of `build`, `check` and `test`. This
requires a compiler with [`--package-dir`](https://github.com/acoliver/andlang/issues/112),
which the current compiler pin lacks.

For acoliver/andlang#20: "Support generated actions with
declared tools, inputs, environment, directory membership, outputs and
host/target roles. Isolate or rerun uncontrolled actions. Detect changed
inputs during a build. Publish immutable results transactionally after
validating complete output manifests."

The first use is decision D015's: "a build step can compile [shaders] and
generate matching `@gpu_layout` structs". More generally, any Andlang
source made by a program, from tables, schemas or another language's
declarations.

## What a package writes

A generated package is a dependency like a Cargo one, with a provider the
compiler leaves to the build tool:

```toml
[dependencies]
tables = { provider = "generate", path = "gen/tables" }
```

`gen/tables/generate.toml` declares the generator. The build tool reads
this file, and the compiler never does, just as it never reads a Cargo
package's `Cargo.toml`:

```toml
[tool]
program = "python3"                 # a name on PATH, or a path inside this directory
args = ["gen.py", "data", "{out}"]
# cache = false                     # for a generator whose inputs cannot be declared

[inputs]
files = ["gen.py", "data/**/*.csv"] # relative to this directory
env = ["TABLES_LOCALE"]             # passed to the tool, and in the key

[outputs]
package = "tables"                  # {out} must become an Andlang package of this name
```

A program inside the directory is written with `/` between its parts, on
Windows too. A `..`, a backslash, a colon or a leading `/` is refused, and
so is a link to a file outside the directory.

`{out}` is the only substitution. Unknown tables and keys are errors,
since a misspelled input would otherwise leave a file out of the key
without a word. Each part of #20's sentence maps to one field:

| #20 asks for | Where |
|---|---|
| declared tools | `[tool]`: a program on `PATH`, or a file in the directory, identified by its digest. An Andlang package as the tool is not supported yet |
| inputs | `[inputs] files`: globs, expanded and hashed before the tool runs |
| environment | `[inputs] env`: the only variables the tool gets, besides `PATH`, `HOME` and `TMPDIR` |
| directory membership | the tool runs in a directory holding copies of the declared input files only |
| outputs | `[outputs]`: what `{out}` must contain, and nothing else |
| host/target roles | the tool runs on the host and the output is for the target, which are the same machine until `--target` exists. The key records the roles as fixed text, not the operating system or architecture |

## The generate action

`andlang generate DIR` writes the package to `DIR/target/andl/gen/NAME`.
A program can use it as an ordinary path dependency. With a `generate`
provider, `build`, `check` and `test` run the generators declared by the
root package in alias order. The alias must match `[outputs] package`.
For a program that also uses Cargo, the build runs these actions:

```
generate (each) -> emit-c -> cargo -> cc-compile (each unit) -> link
```

Its key holds:

- the key schema;
- the tool's identity: its digest, and `program` as the declaration writes
  it, since one file can act as several tools by the name it is called by;
- for a program found on `PATH`, the absolute path it was found at, since
  it runs there and can act on that;
- the arguments;
- each input file's path relative to the declaration, with its digest;
- each declared variable's name and value (unset ones as unset);
- the declared output;
- the host and target roles, as fixed text.

No other absolute path is in it. Checkouts share the result if they use a
program of their own directory, which runs from a copy, or find the same
one on `PATH`.

Running it:

1. **Expand and hash the inputs**, and fail if a declared glob matches
   nothing, so a typo is not an empty input set.
2. **Make a work directory** in the store's staging. Copy in only the
   declared inputs, at their relative paths, checking each copy against
   the digest in the key, and create an empty `out`. Copies rather than
   links, so an edit made while the tool runs cannot reach it.
3. **Run the tool** there with the declared environment and `{out}`
   replaced by the path of `out`, taking a job slot like any compile. A
   generator that runs `andlang build` in the same store is lent that
   slot (`store.md`, "A build inside a build").
4. **Validate the whole output before storing anything.** `out` must hold
   `andlang.toml` naming the declared package, `src/**/*.and` and nothing
   else, with no links and no files outside `src` except the manifest. The
   manifest must have a `[package]` table with the declared name and a
   version and edition that are not empty, describe a library, and have no
   `[dependencies]` of its own (a generated package is a leaf, for now). The
   source is not compiled here, so an error in it is reported by the build
   that uses the package.
5. **Hash the inputs again.** If one changed while the tool ran, say so.
   The result still matches the key, since the tool read the copies, and
   the next build picks the edit up. An input deleted meanwhile, or a new
   file that a glob matches, is not reported here. The next build expands
   the globs again and sees both.
6. **Store each output file as a blob, then publish the result's manifest**
   whole, by a hard link to a finished file, so a result is either complete
   or absent.

A hit materializes the package as a view under
`target/andl/gen/<name>`, linked from the store like the program. Files
the package no longer has are removed from the view.

## Uncontrolled actions

A tool can read what it was not given: an absolute path, the network, the
clock. Running it in a directory of only declared inputs catches relative
reads, which are the usual mistake, as failures. It does not catch the
rest, and portable process isolation does not exist on macOS and Linux
alike without root. `PATH`, `HOME` and `TMPDIR` are also passed to every
generator without being in its key. One whose output depends on them must
declare them in `env`. The operating system and architecture are not in the
key either. A script that writes different files on each has one key for
all of them, so do not share a store between such machines. So:

- `cache = false` in `[tool]` marks a generator whose inputs cannot be
  declared. It runs on every build. Its files are stored for that build,
  without a manifest, so no other build reuses them.
- `andlang generate DIR --check` runs a generator twice in separate work
  directories, publishes neither, and fails naming the files that differ, so
  a nondeterministic tool is found before its results are shared.

## What the tests show

`tests/cli` section 12 uses a shell generator over CSV files:

- the package it writes is laid out, and a program uses it as a dependency;
- a repeat and an edit to an undeclared file are hits, and an edit to a
  declared input runs it again;
- a declared variable is in the key, and another variable is not;
- an input edited while the generator runs is reported, the result is the
  one for what it read, and the next run uses the edit;
- `--check` passes a deterministic generator and names the file a
  nondeterministic one changed;
- reading an undeclared file fails, because it is not in the work
  directory;
- a stray output file is refused, and so is a declared input that
  matches nothing.

Two negative controls fail these checks. Leaving the variables out of the
key fails two of them, and accepting any output file fails the stray-file
check.

`tests/generate/generated.sh` takes the path to `andlang-build` and uses
`ANDLANG_COMPILER`, `ANDLANG_STD_DIR` and `ANDLANG_RUNTIME_DIR`. It checks
`build`, `check` and `test` with a generated dependency. A second checkout
reuses the generated package, check, C emission and link results. Editing
one CSV row changes the program's output from 49 to 50. With `cache = false`,
changing only an undeclared file changes the output from 150 to 250.
The script also checks that `tree`, `tree -i`, `why` and `metadata` do not
run the generator, even when a Cargo crate shares its directory. The driver
refuses a transitive declaration.

## How the compiler finds the package

The driver passes `--package-dir tables=DIR` once per generated alias.
`DIR` is a private snapshot of the pinned outputs. Another build can
update `target/andl/gen/tables` without changing the files this compiler
reads. The compiler reads `DIR/andlang.toml` and the library sources,
including `src/lib.and`. It never runs the generator or looks for sources
under `gen/tables`.

Only the root package can declare a generated dependency. The compiler
refuses missing or duplicate mappings and mappings for unknown aliases,
ordinary paths or Cargo dependencies. A generated library cannot declare
dependencies of its own.

The driver records the alias, the digest of the generator inputs and each
output's relative name and content digest in the inputs to `check` and
`emit-c`. The snapshot directory does not enter either action's digest.
This lets two checkouts reuse a result and distinguishes different outputs
from an uncached generator with identical declared inputs.

## Through an action request

`andlang action` (`docs/design/actions.md`) runs a program's generators as
`build` does, with the same keys, so the two share results. It lays each
package out only where the compiler reads it, not under the package's
`target/andl/gen`, and lists the declaration, the program, the declared
inputs and the generator's directories in `read` and the depfile. A
generator with `cache = false` or `[inputs] env` makes the request run on
every build, since no depfile can name what it depends on.

## Not in the first version

- **Native outputs**: C headers, objects and libraries. The compiler
  cannot import C headers yet, so a generated header has no consumer. A
  generated static library could be linked as Cargo's is, once a case
  needs it.
- **Generated files inside a package that also has hand-written ones.**
  A generated package is its own package, imported by alias. This keeps
  every file's owner clear, and needs nothing from the compiler beyond the
  above.
- **Another target.** The roles are recorded, but host and target are the
  same machine until `--target` exists.
- **An Andlang program as the tool**, built for the host by the same
  build. `tool.package` is refused, naming this.
