# Generated actions

Status: proposal, for acoliver/andlang#20 (compiler side: acoliver/andlang#112): "Support generated actions with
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
program = "python3"                 # found on PATH, or
# package = "tools/tablegen"        # an Andlang package, built for the host
args = ["gen.py", "data", "{out}"]

[inputs]
files = ["gen.py", "data/**/*.csv"] # relative to this directory
env = ["TABLES_LOCALE"]             # passed to the tool, and in the key

[outputs]
package = "tables"                  # {out} must become an Andlang package of this name
```

`{out}` is the only substitution. Each part of #20's sentence maps to
one field:

| #20 asks for | Where |
|---|---|
| declared tools | `[tool]`: a program on `PATH` identified by its digest, or an Andlang package in the workspace |
| inputs | `[inputs] files`: globs, expanded and hashed before the tool runs |
| environment | `[inputs] env`: the only variables the tool gets, besides `PATH`, `HOME` and `TMPDIR` |
| directory membership | the tool runs in a directory holding only the declared input files |
| outputs | `[outputs]`: what `{out}` must contain, and nothing else |
| host/target roles | `[tool]` is a host role. A `package` tool is built for the host, and the output is consumed for the target |

## The generate action

It runs before `emit-c`, and once per generated package the build reaches:

```
generate (each) -> emit-c -> cargo -> cc-compile (each unit) -> link
```

Its key holds:

- the key schema;
- the tool's identity: the program's path and digest, or the host build's
  link key for a `package` tool;
- the arguments;
- each input file's path relative to the declaration, with its digest;
- each declared variable's name and value (unset ones as unset);
- the declared output;
- the host and target the tool and output are for.

No absolute path is in it, so checkouts share the result, as with every
other action.

Running it:

1. **Expand and hash the inputs**, and fail if a declared glob matches
   nothing, so a typo is not an empty input set.
2. **Make a work directory** in the store's staging. Hard-link in only the
   declared inputs, at their relative paths, and create an empty `out`.
3. **Run the tool** there with the declared environment and `{out}`
   replaced by `out`, taking a job slot like any compile.
4. **Validate the whole output before storing anything.** `out` must hold
   `andlang.toml` naming the declared package, `src/**/*.and` and nothing
   else, with no links and no files outside `src` except the manifest. The
   manifest must be one the compiler accepts, with no `[dependencies]`
   of its own (a generated package is a leaf, for now).
5. **Hash the inputs again.** If one changed while the tool ran, fail with
   its name, as `emit-c` does for sources, and store nothing.
6. **Store each output file as a blob, then publish the result's manifest**
   in one rename, so a result is either complete or absent.

A hit materializes the package as a view under
`target/andl/gen/<alias>`, linked from the store like the program.

## Uncontrolled actions

A tool can read what it was not given: an absolute path, the network, the
clock. Running it in a directory of only declared inputs catches relative
reads, which are the usual mistake, as failures. It does not catch the
rest, and portable process isolation does not exist on macOS and Linux
alike without root. So:

- `cache = false` in `[tool]` marks a generator whose inputs cannot be
  declared. It runs on every build and its result is never stored.
- `andlang-build generate --check` runs a generator twice in separate work
  directories and compares the outputs, so a nondeterministic tool is
  found before its results are shared.

## What the compiler must do

Two things are needed from the compiler (acoliver/andlang):

1. **Accept `provider = "generate"`** with a `path`, as it accepts
   `cargo` (#34), and leave the entry to the build tool.
2. **Find the generated package.** It reads every dependency from the
   manifests itself. Today nothing tells it that `tables` is at
   `target/andl/gen/tables` rather than `gen/tables`. Two ways:
   - **a.** A flag such as `--package-dir tables=DIR` for `emit-c`, `check`
     and `test`, which the build tool passes. The resolution stays the
     build tool's, as build-architecture.md section 4 says it should be.
   - **b.** A fixed rule: a `generate` dependency at `path = P` is read
     from `target/andl/gen/<alias>` beside the manifest.

   I prefer (a), because it does not put a build-tool layout into the
   language. It is the compiler lead's choice.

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
