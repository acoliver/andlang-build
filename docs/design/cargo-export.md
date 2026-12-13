# Exporting an Andlang library as a Cargo crate

Status: the first slice of acoliver/andlang#22, built
(`pkgs/build/src/cargo_export.and`, `tests/cargo` section 15). #22 says to
"begin with existing build --lib, tools/one_crate and explicit fixture
glue. Prove packaging and freshness now." This does that for the
ordinary-Cargo half. The managed-development half (`cargo-andlang`,
shared libraries chosen per run) is later work.

```
andlang package --for cargo [DIR] [-p NAME] [--no-license] [--no-verify]
andlang cargo-shim                     (run by the crate's build script)
```

## What a crate holds

`package --for cargo` turns an Andlang library package into a Cargo source
package at `target/andl/package/cargo/NAME-VERSION/`:

| File | What |
|---|---|
| `Cargo.toml` | the package, `links = "andlang_NAME"`, the license file, and `include` naming exactly the files below |
| `build.rs` | the build shim: finds `andlang` (`ANDLANG`, or `PATH`) and runs `andlang cargo-shim`. Nothing else |
| `src/lib.rs` | the façade: the C declarations, a safe Rust function per projected export with the Andlang doc comment, the library's identity, and a test that every export links |
| `andlang/` | the library: its normalized manifest and `src/**/*.and`, chosen as `package` chooses them (`package.md`), with `src/lib.and` placed as `src/main.and` (see below) |
| `andlang-deps/NAME/` | each Andlang package the library depends on, directly or not, chosen the same way, with its license files |
| `andlang-interface.json` | the interface: each export's C name, Andlang and Rust names, parameter and result types; each export not projected, with why; the compiler revision and tool protocol it needs |
| `README.md` | what the crate is, what it needs to build, and the supported-surface report |
| `LICENSE*` | the package's license files |

The compiler's `build --lib` builds a package whose root is `src/main.and`,
taking its `@export` functions as the library's roots, and refuses a
package whose root is `src/lib.and`. So the crate carries the library with
that one file renamed. The path dependencies between the carried packages
are rewritten to point inside the crate: `../andlang-deps/NAME` from the
library, `../NAME` between dependencies. Two packages of one name are
refused, since they would share a directory.

Every file is generated from the package's meaning, in a fixed order, so
the same package gives the same bytes. No absolute path appears in any of
them.

## The façade

Exports whose parameters and result are scalars are projected: `i8` to
`i64`, `u8` to `u64`, `isize`, `usize`, `f32`, `f64` and `bool`, which
have the same representation in C, Andlang and Rust. Each becomes a safe
Rust function of the same name:

```rust
/// Adds two numbers.
pub fn add(a: i32, b: i32) -> i32 {
    // SAFETY: Andlang code is memory-safe, and these arguments are scalars passed by value.
    unsafe { sys::calc_add(a, b) }
}
```

- **Rust keywords.** A parameter or function named with a Rust keyword is
  written as a raw identifier (`r#box`).
- **Exports that are not projected.** Any other export, such as one taking
  a pointer, is left out of the façade. It is listed in `README.md` and the
  interface file with the reason. Its symbol is still in the archive.
- **Panics.** A panic in the library ends the process, as for any Andlang
  library (D010). The README says so.

## Building: `andlang cargo-shim`

The build policy is the Andlang toolchain's. Cargo runs `build.rs`, which
runs `andlang cargo-shim`, which:

1. **Refuses another target.** `TARGET` must equal `HOST`, since the
   toolchain builds for the host only.
2. **Checks the toolchain.** The compiler revision must be the one the
   interface file names. Otherwise it fails with both revisions and what to
   do. A missing toolchain is reported by `build.rs` itself: it cannot run
   `andlang`, and says to install the toolchain or set `ANDLANG`. Nothing is
   downloaded.
3. **Takes the archive from the shared store (#20), or builds it there.**
   The key holds the compiler and C compiler identities, the `CC_KEYED`
   variables, the profile, the library name and the digest of every file
   in `andlang/` and `andlang-deps/`, so an edit to a dependency rebuilds. On a hit the stored archive is linked into `OUT_DIR`. On a miss
   the shim takes the key's producer lock, builds with the compiler's
   `build --lib` on the package in `andlang/` (release when Cargo's `PROFILE`
   is `release`), stores and publishes the result, and links it in. So
   every consumer, target directory and checkout that builds the same
   library with the same toolchain shares one build. The outcome, `built`,
   `waited` or `hit`, and the key are written to `OUT_DIR/andlang-build.txt`.
   On Linux, Cargo puts the consumer's own target directories on
   `LD_LIBRARY_PATH` for build scripts. That variable is keyed, since it
   changes what the C tools load, so the shim first removes the entries
   inside the target directory, for the key and for the tools alike.
   Otherwise every consumer had its own key: section 15c found this on
   Linux and not on macOS, where Cargo uses another variable.
4. **Writes the identity.** It writes the archive's SHA-256 into
   `OUT_DIR/andlang_identity.rs`, which `lib.rs` includes as
   `ANDLANG_LIBRARY_DIGEST`. D025 found that a crate which only links an
   archive can let `cargo test` run a binary linked with the previous
   library when incremental compilation is on. Compiling the archive's
   digest into the crate closes that.
5. **Prints the directives:** `rerun-if-changed` for every Andlang source
   and the interface file, `rerun-if-env-changed` for the toolchain's
   variables, and the link search path and `static=andlang_NAME`.

## Verification

Unless `--no-verify`, `package --for cargo` then runs Cargo on a copy, offline:

- `cargo package --list` must list the generated files, plus only what
  Cargo adds itself (`Cargo.toml.orig`, `Cargo.lock`).
- `cargo package` builds the packaged crate as a registry would unpack it.
- `cargo test` in that unpacked copy runs the façade's link test.
- `cargo doc` in that copy must produce the crate's documentation.

Cargo missing is an error, exit 2, unless `--no-verify`.

## Rust crates the Andlang code calls

An Andlang package names a crate from crates.io with `provider = "cargo"`,
`package` and `version` (`cargo.md`), and calls its C functions through
`extern "C"`. In an exported crate, each such crate, from the library or any
package it carries, becomes an ordinary dependency of the generated crate,
with the same version requirement and the features of every package that
names it:

```toml
[dependencies]
"libz-sys" = { version = "1", features = ["static"] }
```

The consumer's Cargo resolves it with the rest of the program, so a crate
the program also uses is built once and shared. Nothing in the Rust façade
names the crate, so `src/lib.rs` links it for the Andlang archive with
`extern crate libz_sys as _;`. Without that line, rustc leaves the unused
crate out, and a program that names only the Andlang library fails to link
(`_crc32` undefined). The archive itself holds no Rust code, so its store
key does not change. The interface lists the crates under
`rust_dependencies`, and the README names them.

## Refused

- **An executable package.** `package --for cargo` exports a library.
- **A package with both `src/lib.and` and `src/main.and`.**
- **A local Cargo package** (`provider = "cargo"` with a `path`), by the
  library or any package it carries. A published crate cannot depend on a
  path, so the package must be published first and named with `package`
  and `version`.
- **Two version requirements for one crate** among the carried packages.
- **A package with no projected export.** The crate would offer nothing.
- **No license file,** unless `--no-license`, as for `package`.

## Tests

`tests/cargo` section 15 (+13) uses `tests/cargo/export-fixture`, a library
with three scalar exports, one taking a pointer, a Rust keyword as a
parameter name, and doc comments. It checks:

- the crate is made, and verified;
- it holds exactly the expected files;
- the façade has doc comments and a raw identifier, and leaves the pointer
  export out;
- the README and interface report the export left out, and why;
- no file names a path on this machine;
- the same bytes on a second run;
- a consumer crate outside the repository, with its own empty
  `CARGO_HOME` and incremental compilation on, calls the exports with
  plain `cargo run`;
- an edit to the Andlang source reaches the consumer's next `cargo run`;
- a consumer-only edit leaves the library `Fresh`;
- a missing toolchain, and a compiler of another revision, are named;
- a program, and a library of two files, are refused.

Section 15c checks the sharing: a second consumer, with its own target
directory and Cargo home, takes the archive the first consumer's build
stored (`hit` with the same key), and both link the same archive by the
digest compiled into each.

Section 15d uses `tests/cargo/export-deps`: a library of two files whose
dependency has a dependency of its own. The crate carries all three, each
with its license, with the paths rewritten and no machine path in any
file; Cargo verifies it; a Rust program calls it; an edit two dependencies
down reaches the next `cargo run`; and a Cargo dependency in the carried
dependency is refused, saying why.

Section 15e uses `tests/cargo/export-rust/zsum`, an Andlang library that
calls zlib's `crc32` through `libz-sys`:

- the crate depends on `libz-sys` as the Andlang manifest names it, links
  it, records it, and Cargo verifies it;
- a Rust program that calls zlib itself and through the Andlang library
  gets the same CRC from both;
- `cargo tree -i libz-sys` shows one `libz-sys` used by the program and by
  the Andlang crate;
- a program that names only the Andlang library still links;
- a local Cargo package and two requirements for one crate are refused.

Section 15b checks how the crate reaches its users:

- a `.env` file and a key beside the Andlang sources are not in the crate;
- `cargo publish --dry-run` to an isolated test registry, a Git index on
  the local disk, packages and builds the crate and stops before uploading;
- published there by hand (the `.crate` and its index entry with the
  checksum), it is used by a program that depends on
  `calc = { version = "0.3.0", registry = "test" }`;
- a program that depends on it through `git = "file://..."` builds and
  calls it;
- `cargo doc` renders the Andlang doc comments on the Rust functions.

No network is used. Public publishing stays explicit: nothing here talks to
crates.io.

The tests run the build tool itself as the crate's `andlang`, with the
compiler named in `ANDLANG_COMPILER`, as the `andlang` command would run
it. Two negative controls fail these checks:

- **A stale provider:** a shim that keeps an archive it already built fails
  the edit check, since the program still prints the old sum.
- **No revision check:** it fails the mismatched-toolchain check.
- **No doc comments in the façade:** it fails the façade check and the
  `cargo doc` check.
- **No `extern crate` line:** the program that names only the Andlang
  library fails to link, and so does verification.
- **The carried dependencies left out of the shim's sources:** the edit
  two dependencies down takes the old archive, and that check fails.
- **Sources left out of the store key:** the build after an Andlang edit
  takes the old archive, so the edit check and the sharing check fail.

## Not yet

- Local Cargo packages, which would have to be published or folded into
  the crate.
- crates.io itself: its index cannot be reached offline, so the dry run
  uses the test registry.
- Types beyond scalars, features and macros.
- `cargo-andlang` and the managed edit loop.
