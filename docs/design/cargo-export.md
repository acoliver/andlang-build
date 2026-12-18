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
    // SAFETY: Andlang code is memory-safe, and these arguments are passed by value and hold no raw pointer.
    unsafe { sys::calc_add(a, b) }
}
```

A `char` passed by value, as a parameter or the result, is projected as
Rust's `char`. Andlang passes a `char` to C as its `u32` code (spec 12),
and Rust's `char` has no C type, so the C declarations use `u32` and the
façade converts. Rust's `char` is always a Unicode scalar value, and so is
Andlang's (spec 3), so `c as u32` loses nothing. On the way back,
`char::from_u32` checks it and panics if it is not one, which would be a
compiler bug:

```rust
/// `c` in upper case, if it is an ASCII letter.
pub fn upper(c: char) -> char {
    // SAFETY: Andlang code is memory-safe, and these arguments are passed by value and hold no raw pointer.
    let code = unsafe { sys::calc_upper(c as u32) };
    char::from_u32(code).expect("an Andlang `char` is a Unicode scalar value")
}
```

The interface records such a parameter as `"type": "u32", "role":
"char"`, and such a result as `"returns": "u32", "returns_role":
"char"`.

Anywhere else, a `char` is written as its `u32` code: a struct field, a
pointer or slice (`capitals(text: *char, len: usize)` becomes
`fn capitals(text: &[u32])`), or a function pointer's signature. Mirroring
it as Rust's `char` there would mean trusting, unchecked, every value
Rust reads back from Andlang memory, where the by-value case checks it.
rustc also reports `char` as not FFI-safe in all three places, and
suggests `u32`. A struct field holding one carries a doc line saying so,
and `"role": "char"` in the interface:

```rust
pub struct Glyph {
    /// An Andlang `char`, as its code (`char::from_u32` reads it).
    pub c: u32,
    pub width: u8,
}
```

Raw pointers to scalars, at any depth (`*u8`, `*mut i32`, `*mut *u8`),
are projected too, in one of two forms:

- **A pointer followed by its length** becomes a slice. The length must be
  a `usize` named `len`, `count`, `NAME_len` or `NAME_count`, where `NAME`
  is the pointer's name. `*T` becomes `&[T]`, `*mut T` becomes `&mut [T]`,
  and the length parameter disappears from the Rust signature, since the
  slice supplies it. The function stays safe: the slice is valid for its
  own length during the call, which is what the C convention promises the
  Andlang function. The name rule keeps a pointer beside an unrelated
  index or size, such as `at(p: *u8, i: usize)`, from being taken for a
  slice.

  ```rust
  /// The sum of the bytes in `data`.
  pub fn sum(data: &[u8]) -> u64 {
      unsafe { sys::bytes_sum(data.as_ptr(), data.len()) }
  }
  ```

- **Any other pointer** stays raw (`*const T`, `*mut T`), and the function
  becomes `pub unsafe fn`, with a `# Safety` section after the Andlang
  doc comment: the pointers are passed as they are, and must be valid for
  what the function does with them.

`@repr(C)` structs and `extern "C" fn` pointers are projected as well:

- **Structs.** Each `@repr(C)` struct with named fields that an export
  uses, directly or through another struct's field, is mirrored in the
  façade as `#[repr(C)] #[derive(Clone, Copy, Debug)] pub struct`, field
  for field, with its doc comment. Rust then lays it out as C does, which
  is what the Andlang compiler promises for `@repr(C)`. A struct can be
  passed and returned by value, pointed to, or passed as a slice
  (`total(rects: *Rect, count: usize)` becomes `fn total(rects: &[Rect])`).
  A struct is not mirrored, and an export using it is not projected, when
  it is not `@repr(C)`, has a private field, has a field of another type
  the façade cannot write, or shares its name with another struct of the
  library. The reason is reported, and it spreads to the structs that
  hold it.
- **Tuple structs.** A `@repr(C)` tuple struct such as
  `pub struct Weighted(pub i32, pub f64)` is mirrored as the Rust tuple
  struct `pub struct Weighted(pub i32, pub f64);`, and the interface lists
  its fields as `0`, `1` and so on, with `"tuple": true`. The compiler's
  parse dump does not record whether a tuple field is `pub`, so the export
  reads the text before each field's type in the source. A field written
  without `pub`, or with `pkg`, makes the struct private, as for named
  fields. Anything else there, such as a comment, is reported instead of
  guessed at.
- **Function pointers.** `extern "C" fn(i32) -> i32` is written as the same
  Rust type, so a Rust program passes its own `extern "C" fn`.
- **When a function is unsafe.** A raw pointer anywhere in a value it
  takes or returns makes it `unsafe`. That includes a struct holding a
  raw pointer by value, such as `peek(pair: Pair)` where `Pair` has a
  `p: *u8`, since the Andlang code will follow that pointer.

The interface file records each parameter's C type and role (`slice`,
`slice_mut`, `len`), whether the function is `unsafe`, and each mirrored
struct's fields.

- **Rust keywords.** A parameter or function named with a Rust keyword is
  written as a raw identifier (`r#box`).
- **Exports that are not projected.** Any other export, such as one using
  a struct with a private field, is left out of the façade. It is listed
  in `README.md` and the interface file with the reason. Its symbol is
  still in the archive.
- **Panics.** A panic in the library ends the process, as for any Andlang
  library (D010). The README says so.

The façade's private `sys` module has a second form, used only in managed
mode (`cargo-andlang.md`), which calls through a table loaded at launch.
The public functions are the same in both modes.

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

## Toolchain provisioning and hosted docs

For acoliver/andlang#22: "Start with a documented installed compatible
Andlang toolchain ... No implicit network bootstrap. Evaluate
self-contained provisioning and hosted docs separately."

**The toolchain is installed, never fetched.** The build script runs
`$ANDLANG`, or `andlang` from `PATH`. If it is missing, the build stops
and says to install it or set `ANDLANG`. If its compiler is another
revision, `cargo-shim` names both revisions (section 15). Nothing is
downloaded.

**Hosted docs.** docs.rs documents a crate with no Andlang toolchain and
no network, and sets `DOCS_RS`. The documentation needs only the façade's
Rust items. So with `DOCS_RS` set, `build.rs` builds and links nothing:
it writes an empty `ANDLANG_LIBRARY_DIGEST`, declares the
`andlang_managed` cfg, and returns. A program built that way would fail
to link, with undefined `calc_*` symbols; only docs.rs sets the variable.
Section 15b checks both sides: `cargo doc` with `ANDLANG` naming nothing
fails and names the toolchain, and with `DOCS_RS=1` it documents the
crate, with no warnings.

**Self-contained provisioning** would ship the compiler's C output in
the crate, so `build.rs` needs only a C compiler. Measured on
`tests/cargo/export-fixture`, with the pinned compiler:

- `andlang emit-c --lib` writes one file of 101,902 bytes, 24,040
  gzipped. The runtime is included, so it compiles with no other file.
  The crate today is 7,110 bytes.
- The C emitted on macOS also compiles on Linux. Its OS-specific runtime
  parts are behind `#if` guards.
- But `@cfg` in the Andlang source is resolved when the C is emitted. A
  library with `@cfg(target_os = "linux")` and `"macos"` versions of a
  function, emitted on macOS, holds only the macOS one. Any library that
  uses `sys` is in that case, since `sys` has dozens of `@cfg` items.

So a self-contained crate would need one C file per target, chosen by
`build.rs` from `CARGO_CFG_TARGET_OS` and `CARGO_CFG_TARGET_ARCH`. It
would need to refuse any other target, and verification would have to
emit and check every file. That is workable for a short list of targets,
but it puts generated code in the published crate, and nothing about the
Andlang sources could be rebuilt from it. It is not built. It would be
an option to `package --for cargo`, after the toolchain is published as
binaries (#48), if requiring an installed toolchain turns out to keep
Rust users away. If the compiler kept `@cfg` as `#if` guards in emitted
C, one file would do.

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
with three scalar exports, one taking and returning a `char`, one taking
and returning a struct `Glyph` that holds a `char`, one taking a slice of
`char`s, one using a struct with a private field, a Rust keyword as a
parameter name, and doc comments. It checks:

- the crate is made, and verified;
- it holds exactly the expected files;
- the façade has doc comments and a raw identifier, takes and returns a
  `char` as Rust's own type over its `u32` code, writes `Glyph.c` and the
  slice as `u32` codes, and leaves out the export using the struct with a
  private field;
- the README and interface report the export left out, and why;
- no file names a path on this machine;
- the same bytes on a second run;
- a consumer crate outside the repository, with its own empty
  `CARGO_HOME` and incremental compilation on, calls the exports with
  plain `cargo run`, including `upper('q')`, `upper('é')` and
  `upper('😀')`, a `Glyph` round trip, and `capitals` over the codes of
  `"AbÉZ"`;
- an edit to the Andlang source reaches the consumer's next `cargo run`;
- a consumer-only edit leaves the library `Fresh`;
- a missing toolchain, and a compiler of another revision, are named;
- a program, and a library of two files, are refused.

Two negative controls fail these checks. With the façade narrowing a
`char` to a byte, `upper('😀')` came back as `\0`. With a `char` in a
struct or slice mirrored as Rust's `char`, the façade read `pub c: char`
and `&[char]`, and the consumer failed to compile.

Section 15c checks the sharing: a second consumer, with its own target
directory and Cargo home, takes the archive the first consumer's build
stored (`hit` with the same key), and both link the same archive by the
digest compiled into each.

These checks compare archives within one store. Separate stores do not
produce the same archive yet. On the pinned compiler, `andlang build
--lib` names the archive member after a temporary file containing its
process id. Its `cc -r` step also records that file's path and
modification time in a debug map. Three fresh stores built the same key
into three different archives, and the compiler alone gives different
bytes when it writes the same output path twice. The machine code is the
same. The cache stays correct because it keys on inputs, but two machines
cannot compare `ANDLANG_LIBRARY_DIGEST` values. This was
[reported on compiler #232](https://github.com/acoliver/andlang/issues/232#issuecomment-7810023293),
whose archive changes touch the same code. A check across two fresh
stores belongs here once a fixed compiler is pinned.

Section 15d uses `tests/cargo/export-deps`: a library of two files whose
dependency has a dependency of its own. The crate carries all three, each
with its license, with the paths rewritten and no machine path in any
file; Cargo verifies it; a Rust program passes `cargo check --offline`
and calls it; an edit two dependencies down reaches the next `cargo run`;
and a Cargo dependency in the carried dependency is refused, saying why.
The consumer prints `ANDLANG_LIBRARY_DIGEST` with its answer. Adding a
module that `more.and` imports puts the file in the crate and changes the
answer from 42 to 45 and the digest. Removing it again takes the file out
of the crate and brings back the first answer and digest. The consumer
keeps incremental compilation on throughout, so a stale archive or a stale
copy of the source would show in the output.

The consumer also has a Rust `#[test]` that calls the library and
compares it with `EXPECT_SIX`. Its `cargo test` passes with 42 before the
edit two dependencies down. After the edit and making the crate again,
it passes with 52 and fails with 42, so `cargo test` links the new
library too. When the crate is not made again, the test still sees 42
and the check fails.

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

Section 15f uses `tests/cargo/export-pointers/bytes`: `sum(data: *u8,
len: usize)`, `fill(out: *mut i32, count: usize, v: i32)`, `at(p: *u8, i:
usize)` and `deref(p: *mut *u8) -> *u8`. The first two become safe slice
functions, the last two `unsafe fn`s with a Safety section. A Rust program
calls all four and gets the right answers, and the crate builds without
warnings.

Section 15g uses `tests/cargo/export-structs/geom`, with structs `Rect`,
`Pair` (a `Rect` and a `*u8`) and `Sealed` (a private field), and the
tuple structs `Weighted(pub i32, pub f64)` and `Half(pub i32, f64)`:

- seven exports are projected, two are not, and Cargo verifies the crate;
- `Rect` and `Pair` are mirrored field for field with `#[repr(C)]`, and
  `Sealed` is not;
- `area(Rect)`, `make() -> Rect`, `total(&[Rect])` and
  `apply(extern "C" fn(i32) -> i32, i32)` are safe;
- `grow(*mut Rect)` and `peek(Pair)` are `unsafe`;
- `open(Sealed)` is reported as not projected, naming the private field;
- `Weighted` is mirrored as a Rust tuple struct and `shift(Weighted, i32)
  -> Weighted` is safe, while `half(Half)` is reported, naming field `1`;
- a Rust program builds a `Rect`, passes structs both ways, passes a
  slice of them and a Rust function, and gets `tag 7 w 3 area 9 total 10
  apply 42 peek 12 shift 42 0.5` with no warnings.

With the tuple-field visibility check disabled, `Half` was mirrored with
its private field made `pub` and eight exports were projected, which the
section's checks fail.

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
- **Mirrored structs without `#[repr(C)]`:** the struct check fails, and
  the consumer gets rustc's warning that `Rect` is not FFI-safe. Its
  answers are still right, because Rust happened to keep C's field order;
  nothing promises that it would.
- **A raw pointer inside a struct ignored:** `peek` becomes safe, which
  fails the unsafe check, and the consumer's `unsafe` block around it
  draws an "unnecessary `unsafe`" warning.
- **Any `usize` after a pointer taken as its length:** `at` becomes a safe
  slice function, which fails the raw-pointer check and the consumer.
- **No `extern crate` line:** the program that names only the Andlang
  library fails to link, and so does verification.
- **The carried dependencies left out of the shim's sources:** the edit
  two dependencies down takes the old archive, and that check fails.
- **Sources left out of the store key:** the build after an Andlang edit
  takes the old archive, so the edit check and the sharing check fail.

## On Windows

`andlang package --for cargo` works on Windows x64 with Rust's GNU
toolchain, as Cargo providers do (`cargo.md`). The generated crate's
build script runs the installed `andlang`, which builds the archive with
MinGW-w64 gcc, and rustc for `x86_64-pc-windows-gnu` links it.

Two things in andlang-build had assumed POSIX:

- **Finding `cargo`.** Verification looked on `PATH` with a second
  lookup that split on `:` and wanted an execute bit, and it said there
  was no `cargo`. There is one lookup now, which splits on `;` and adds
  `.exe` on Windows and wants an execute bit elsewhere. `lint` uses it
  for ast-grep too.
- **The file list.** `cargo package --list` prints `andlang\src\main.and`
  on Windows. Verification compares it with the generated files' names,
  so it reads `\` there as `/`.

The `windows` workflow exports `tests/cargo/export-fixture`:

- the crate is verified;
- a Rust program outside the repository gets `add 5 upper Q capitals 1`
  through plain `cargo run`;
- after an edit to the Andlang source and making the crate again, the
  next `cargo run` gets `add 105`.

Managed mode works there too (`cargo-andlang.md`, "On Windows").

### Rust's MSVC toolchain

Rust on Windows defaults to the MSVC target, `x86_64-pc-windows-msvc`.

- **Statically linked, refused.** The archive comes from the compiler's
  `build --lib`, which uses gcc, `cc -r`, `objcopy` and `ar`, and MSVC's
  `link.exe` cannot use it. When Cargo's `TARGET` is a `*-windows-msvc`
  target, `cargo-shim` stops before building anything. It says to use
  Rust's GNU toolchain, or `andlang cargo run`. Without this, the failure
  came later from `link.exe`, with no word of the cause.
- **Managed mode works.** The library is a DLL built by MinGW-w64 gcc and
  loaded with `LoadLibraryW`. Only C calls cross between it and the
  program, so the two C runtimes never meet. The `windows` workflow runs
  the managed loop with `RUSTUP_TOOLCHAIN=stable-x86_64-pc-windows-msvc`.
  Cargo runs again for the other toolchain, and after an Andlang edit
  only the DLL is rebuilt and the program prints the new result.

Probes on the runner (actions runs 49498636144 and 49499665371) show
what static MSVC support would take:

- `emit-c --lib`'s output, compiled with `clang
  --target=x86_64-pc-windows-msvc` and archived with `llvm-lib`, links
  into an MSVC Rust program and works. `cl.exe` cannot compile the
  emitted C.
- A second library in the same program fails with `LNK2005: and_rt_...
  already defined`. The runtime's functions have external linkage, and
  COFF has no visibility for `objcopy` to hide them by.
  `llvm-objcopy --keep-global-symbol` is not supported for COFF.

So it needs the compiler to give non-exported symbols internal linkage
in `--lib` output, and to make a `.lib` for an MSVC-targeting C compiler.
That is asked in acoliver/andlang#232. andlang-build would
not copy the compiler's C flags and archive steps to do it alone.

## Not yet

- Local Cargo packages, which would have to be published or folded into
  the crate.
- crates.io itself: its index cannot be reached offline, so the dry run
  uses the test registry.
- `@repr(C)` enums, which the compiler does not build yet (E0200 in
  stage 0); features and macros.
- Unions and generic `@repr(C)` structs, which the compiler refuses:
  `union` is reserved (E0104) and a `@repr(C)` struct cannot be generic
  (E0910). A library cannot export them, so there is nothing to project.

`cargo-andlang` and the managed edit loop, once listed here, are built
(`cargo-andlang.md`).
