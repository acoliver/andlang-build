# Exporting an Andlang library as a Cargo crate

Status: the first slice of acoliver/andlang#22, built
(`pkgs/build/src/cargo_export.and`, `tests/cargo` section 15). #22 says to
"begin with existing build --lib, tools/one_crate and explicit fixture
glue. Prove packaging and freshness now." This does that for the
ordinary-Cargo half. [Managed development](cargo-andlang.md) uses the
same crate with a shared library selected for each run.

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
| `src/lib.rs` | the façade: the C declarations, a Rust function per projected export with the Andlang doc comment, `unsafe` where the caller must uphold something (below), the library's identity, and a test that every export links |
| `andlang/` | the library: its normalized manifest and `src/**/*.and`, chosen as `package` chooses them (`package.md`), with its root `README*` and `NOTICE*` files. Its license files are at the crate's root instead |
| `andlang-deps/NAME/` | each Andlang package the library depends on, directly or not, chosen the same way, with its root `README*`, `NOTICE*` and license files |
| `andlang-interface.json` | the interface: each export's C name, Andlang and Rust names, parameter and result types; each export not projected, with why; the crate format, and the compiler revision and tool protocol it needs |
| `README.md` | what the crate is, what it needs to build, and the supported-surface report |
| `LICENSE*` | the package's license files: root files whose names start with `LICENSE`, `LICENCE` or `COPYING`, in any case |

The compiler's `build --lib` builds a package whose root is `src/main.and`
and refuses one whose root is `src/lib.and`. The crate carries the library
with its own file names. When the shim stages the sources for the compiler,
it adds a `src/main.and` holding only `import self.lib`. A module of the
library can therefore import `self.lib`, as it can in the original package.
The path dependencies between the carried packages
are rewritten to point inside the crate: `../andlang-deps/NAME` from the
library, `../NAME` between dependencies. Two packages of one name are
refused, since they would share a directory.

Every file is generated from the package's meaning, in a fixed order, so
the same package gives the same bytes. The exporter writes no absolute path
into any of them. Sources, READMEs and notices are copied as they are, so a
path their author wrote stays.

## The façade

Exports whose parameters and result are scalars are projected: `i8` to
`i64`, `u8` to `u64`, `isize`, `usize`, `f32`, `f64` and `bool`, which
have the same representation in C, Andlang and Rust. Each becomes a safe
Rust function of the same name:

```rust
/// Adds two numbers.
pub fn add(a: i32, b: i32) -> i32 {
    // SAFETY: Andlang code is memory-safe, and these arguments are passed by value and hold no raw pointer.
    andlang_entry::run(|| unsafe { sys::calc_add(a, b) })
}
```

**One thread at a time.** The pinned runtime keeps its allocation count and
its I/O state in plain C globals, so two threads inside one library race.
Each façade function enters through `andlang_entry::run`, which holds a
mutex for the crate. Calls from several threads are safe and run one after
another. A callback that Andlang calls may call the same library again on
the same thread, which already holds the mutex. Two uses can deadlock:

- a callback that waits for another thread which calls the same library;
- two libraries whose callbacks call each other, entered in opposite orders
  by two threads.

The README of a crate whose functions or structs take a callback says so.

The mutex covers calls through the façade only. C code that calls the
exported symbols directly must do its own locking. Atomic or thread-local
runtime state in the compiler would remove the need for the mutex.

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
    char::from_u32(andlang_entry::run(|| unsafe { sys::calc_upper(c as u32) })).expect("an Andlang `char` is a Unicode scalar value")
}
```

The interface records such a parameter as `"type": "u32", "role":
"char"`, and such a result as `"returns": "u32", "returns_role":
"char"`.

Anywhere else, a `char` is written as its `u32` code: a struct field, a
pointer or slice (`capitals(text: *char, len: usize)` becomes
`unsafe fn capitals(text: &[u32])`), or a function pointer's signature. Mirroring
it as Rust's `char` there would mean trusting, unchecked, every value
Rust reads back from Andlang memory, where the by-value case checks it.
rustc also reports `char` as not FFI-safe in all three places, and
suggests `u32`. A struct field holding one carries a doc line saying so,
and in the interface `"role": "char"` and its Andlang type, as in
`"andlang_type": "char"`.

A function that takes such a code from Rust is `unsafe`, whether the code is
in a struct, behind a pointer, in a slice or returned by a callback: Rust can
put any `u32` there, and Andlang code may assume a Unicode scalar value. The
heading `# Safe slices` (below) does not change that. A function that only
gives Rust such codes stays safe.

```rust
pub struct Glyph {
    /// An Andlang `char`, as its code (`char::from_u32` reads it).
    pub c: u32,
    pub width: u8,
}
```

Raw pointers to scalars, at any depth (`*u8`, `*mut i32`, `*mut *u8`),
are projected too, in one of two forms:

- **A pointer followed by its length** becomes a slice. The length must be a
  `usize` named `len`, `count`, `NAME_len` or `NAME_count`, where `NAME` is
  the pointer's name. `*T` becomes `&[T]`, `*mut T` becomes `&mut [T]`, and
  the length parameter disappears from the Rust signature, since the slice
  supplies it. The function is `unsafe` unless its doc comment has the
  heading `# Safe slices` on a line of its own. The heading must start the
  line and come before any code fence and any `<` in the comment, so the
  same words in an example or an HTML comment do not count. With it, the
  library's author promises that any slice is a valid argument, including
  an empty one: the length counts elements of `T`, and the function touches
  no others, keeps no pointer after it returns, and writes only through
  `*mut T`. The exporter does not check this. A function that counts
  something else, such as two-byte records behind a `*u8`, must give the
  length another name. The name rule also keeps a pointer beside an
  unrelated index or size, such as `at(p: *u8, i: usize)`, from being taken
  for a slice.

  ```rust
  /// The sum of the bytes in `data`.
  ///
  /// # Safe slices
  ///
  /// Reads `len` bytes during the call.
  pub fn sum(data: &[u8]) -> u64 {
      andlang_entry::run(|| unsafe { sys::bytes_sum(data.as_ptr(), data.len()) })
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
- **Function pointers.** A parameter `extern "C" fn(i32) -> i32` is written
  as the same Rust type, so a Rust program passes its own `extern "C" fn`.
  An export that could give Rust an Andlang function is not projected,
  because Rust could call that function without the library's mutex. That
  covers a function as the result, one passed to a callback, and a pointer
  to one. A function hidden behind a `*void` or an integer is not seen.
- **When a function is unsafe.** A raw pointer anywhere in a value it
  takes or returns makes it `unsafe`. That includes a struct holding a
  raw pointer by value, such as `peek(pair: Pair)` where `Pair` has a
  `p: *u8`, since the Andlang code will follow that pointer. It also
  includes a callback that returns either.

The interface file records each parameter's C type and role (`slice`,
`slice_mut`, `len`), whether the function is `unsafe`, and each mirrored
struct's fields.

- **Rust keywords.** A parameter or function named with a Rust keyword is
  written as a raw identifier (`r#box`).
- **Parameters named like a constant.** Rust reads a parameter as a pattern,
  where the name of a constant or a tuple struct means that item. A
  parameter called `ANDLANG_INTERFACE`, `ANDLANG_LIBRARY_DIGEST`, `Some`,
  `None`, `Ok`, `Err` or like a mirrored tuple struct gets a `_` at its end.
  So does one called `_`, which names nothing in Rust. A function, struct
  or field called `_` is refused.
- **Names that collide.** Two exports that would have one Rust name are
  refused, and so is a mirrored struct named like one of the façade's own
  modules.
- **Exports that are not projected.** Any other export, such as one using
  a struct with a private field, is left out of the façade. It is listed
  in `README.md` and the interface file with the reason. Its symbol is
  still in the archive, unless the export is under a `@cfg` the build does
  not select. The README says which of the two applies.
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
   in `andlang/` and `andlang-deps/`, so an edit to a dependency rebuilds.
   The shim checks the projected interface before looking up the archive.
   On a hit, including after waiting on another producer, it rechecks
   the snapshot before linking the archive into `OUT_DIR`. On a miss
   the shim takes the key's producer lock, builds with the compiler's
   `build --lib` on the package in `andlang/` (release when Cargo's `PROFILE`
   is `release`), stores and publishes the result, and links it in. So
   every consumer, target directory and checkout that builds the same
   library with the same toolchain shares one build. The outcome, `built`,
   `waited` or `hit`, and the key are written to `OUT_DIR/andlang-build.txt`.
   Both producers capture each planned file once. The compiler parses a
   scratch copy of those bytes for the Rust declarations, and the same
   bytes go into the crate. Loading the package graph reads the sources
   earlier for its own digests, which the crate does not use.

   The consumer has a separate boundary: its sources are read once into a
   snapshot, keyed from that read, and the compiler builds from a staged
   copy of the snapshot, never from the crate, so an edit while the compiler
   runs cannot mix two versions of an input into one archive. The captured
   manifests are validated from the captured bytes only: each `path`
   dependency is folded from the manifest's snapshot-relative directory,
   absolute, drive-letter, backslash, and escaping paths are refused, and
   the folded destination's `andlang.toml` must itself be in the snapshot.
   The manifest name is matched exactly, so a differently cased name is an
   alias, not a manifest, and a `provider` entry with a `path` is not a
   captured Andlang package. After the build the crate is re-read and
   compared, by path and by the digest stored in the snapshot; if the set of
   sources or any byte changed, the build fails before publication, naming
   the first changed path, and nothing is stored under the stale key, and
   the next build sees the edit. An edit that is made and reverted between
   the two samples is not seen, as with every other sampled check. The
   compiler and native tools, std and runtime must remain fixed during a
   build. Replacements between builds are supported; the shim does not
   snapshot the installation.

   The shim verifies the projected export interface against the exact
   captured native source, before accepting a hit or publishing a
   miss. It re-projects the exports from the snapshot's root package
   bytes with the same `find_exports` parser and interface generation
   the producer used, using the pinned compiler, and compares the
   projection with `andlang-interface.json` and the façade in
   `src/lib.rs`. A changed exported signature under the same C
   symbol, a changed `@repr(C)` struct layout, a new or dropped
   export, a package name or version that no longer matches the
   captured manifest, or a stale `src/lib.rs` is refused before the
   archive is linked or stored. An edit to a private body that keeps
   every projected signature passes, and a source-only file added or
   removed under `andlang/` or `andlang-deps/` is still accepted when
   the interface does not change. The verification uses the same
   snapshot for the key, the interface check and the compilation.
   The shim rechecks the bytes of both the JSON and Rust files before
   storing a new archive or linking a hit, including after a wait.
   It checks the projected interface only: it does not validate
   general ABI, struct padding, or the native archive's symbols.
   The parser must succeed for every captured root-package source and
   return a readable dump with a `file` root. Only `src/lib.and` and the
   modules its `self` imports reach, directly or indirectly, contribute
   exports and structs. `self.a.b` names `src/a/b.and`, not `src/a.b.and`.
   The projection skips conditional exports and types, including test
   items. It does not evaluate the compiler's `@cfg` predicates. A library
   with no remaining exports cannot produce a Rust crate. Section 46 calls
   an imported module's export through both stock and managed consumers
   and checks that an unimported export and a test export are absent.

   A selective import can rename a type, as in
   `import self.wire.{Wide as Packet}`. The projection resolves a type
   name only to a struct the module declares or imports by its own name.
   An export or a field that uses a renamed import, a type alias or a type
   of another package is skipped, even if another module declares a struct
   with that name. Section 49 checks this with two layouts.

   The shim reads the Rust dependencies again from the captured manifests.
   It refuses the crate if a package, version or feature differs from
   `rust_dependencies` in the JSON, or from the dependencies in the
   generated `Cargo.toml`. It also refuses a `Cargo.toml` whose package
   name, version, `links` or `[package.metadata.andlang]` differs from the
   interface file.

   A static archive leaves the libraries that `@link` names to the final
   link, so the shim prints a `rustc-link-lib` line for each one. It reads
   them from the modules the build loads, in the library and its
   dependencies, and evaluates `@cfg` as the compiler does for this host
   and profile. A name Cargo's directive cannot carry is refused. A managed
   provider is a shared library, and its key does not cover the libraries
   that `@link` names, so the driver refuses `@link` there.

   The comparison accepts CRLF checkouts of the generated Rust and JSON.
   The archive still uses the native source bytes as checked out. The
   producer removes `kind = ["lib"]` from the carried root manifest so the
   pinned compiler can build it with `--lib`. Dependencies keep their own
   kinds.

   The archive compiler and the C probes use the same C tool environment.
   The driver supplies the selected `CC`, std and runtime paths to the
   compiler. Wrappers cannot rely on arbitrary caller variables. `PATH`,
   home and temporary directories are passed through for tool operation;
   wrappers must not use them to select unrecorded build options.
   On Linux, Cargo puts the consumer's own target directories on
   `LD_LIBRARY_PATH` for build scripts. That variable is keyed, since
   it changes what the C tools load, so the shim removes the entries
   inside the target directory, passes the normalized value to
   detection, and passes it explicitly to the compiler it starts, so
   the probes, the key and the build all use the same value. On other
   hosts, and for managed providers, the ambient value is kept.
   Otherwise every consumer had its own key: section 15c found this
   on Linux and not on macOS, where Cargo uses another variable.
4. **Writes the identity.** It writes the archive's SHA-256 into
   `OUT_DIR/andlang_identity.rs`, which `lib.rs` includes as
   `ANDLANG_LIBRARY_DIGEST`. D025 found that a crate which only links an
   archive can let `cargo test` run a binary linked with the previous
   library when incremental compilation is on. Compiling the archive's
   digest into the crate closes that. The file also asserts, when rustc
   compiles it, that `ANDLANG_INTERFACE` in `lib.rs` is the interface the
   shim checked. If the crate is made again with another interface between
   the build script and rustc, the build fails and the next one starts over
   (section 50). A change that leaves the interface alone, such as a new
   function body, passes this check: that build links the archive of the
   sources the shim read, and the next one sees the edit.

   `package --for cargo` and `andlang cargo` take turns through the crate's
   lock. Stock Cargo takes no lock, and `package` replaces the crate's
   directory, which is rustc's working directory when it compiles a path
   dependency outside the workspace. Packaging a crate while stock Cargo
   builds it can therefore stop rustc with an error about its working
   directory. The next build is not affected.
5. **Prints the directives:** `rerun-if-changed` for the `andlang` and
   `andlang-deps` roots, `Cargo.toml`, `src/lib.rs` and the interface file,
   `rerun-if-env-changed` for the toolchain's variables, and the link search
   path, `static:+whole-archive=andlang_NAME` and the libraries `@link`
   names. Cargo does not notice when one of those libraries is replaced, so
   the shim also watches the directories the linker searches for them,
   including those in Cargo's Rust flags. A relative directory there makes
   the script run on every build, because the shim is not told where rustc
   resolves it. The
   `andlang` and `andlang-deps` roots are watched as directories, when they
   exist, so a source added or removed under either root, including a
   carried dependency's source root, reruns the script. Files under a
   watched directory are not watched again. `OUT_DIR` is never watched, so
   the files the shim writes do not make the next run dirty. `PATH` is
   watched as an environment change: a bare compiler, `CC`, `ar` or
   `objcopy` name resolves through it, so a change in the first match
   changes what the shim runs even when every named variable is unchanged.
   The `CC_KEYED` variables are watched as environment changes, and the
   compiler, std and runtime paths, the compiler revision files beside the
   compiler, and the resolved C compiler file are watched when they exist.
   The revision check, digest, watch and build use the same Andlang compiler
   path. The archive key includes that path and the C executable's digest. A
   wrapper replaced at the same path therefore invalidates the archive even
   when its version output stays the same. Both static and managed builds
   include the linker identity. The static shim also hashes and watches `ar`
   and, except on macOS, `objcopy`. It finds them on `PATH`, as the compiler
   does. It watches the linker files named by the C driver as well.

   Existing Fresh consumers need a one-time rebuild after this
   change: `cargo clean -p calc`, then build again. The new watches
   apply on the rebuild, and the crate stays Fresh after that.
   Without the clean, a stored fingerprint taken before the new
   watches were added can stay Fresh on the first build.

   Five limits remain. A file whose contents change while its
   modification time is restored stays Fresh: `rerun-if-changed`
   compares timestamps, and the check takes no other input from a
   file it did not hash. A higher-priority executable newly
   introduced on an unchanged `PATH` is not seen: `PATH` itself is
   watched, not the directories it names, so an entry that appears
   ahead of the previous first match changes what a bare name
   resolves to without changing any watched input. A revision file
   that does not exist when the script runs is not watched, so
   creating it is not seen until some other input changes. A symbolic
   link above a watched path, such as `current` in `current/include`, can
   be pointed at another tree unseen if nothing there is newer than the
   last run; a link that is itself the watched path is seen. A file that
   only becomes executable is not seen either, because that does not
   change its modification time.

   The directories on `PATH` are left out because Cargo compiles the
   crate, and what depends on it, again each time the script runs.
   Watching them would do that whenever any program is installed in one
   of them, and on every build if one does not exist or holds the target
   directory. After installing a new `cc`, `ar`, `objcopy` or linker ahead
   of the old one, run `cargo clean -p` with the crate's name.

   For a multiword `CC` such as `ccache cc`, the probe, key and build use
   all the words. The files the words name are hashed and watched: a path
   alone or after `=`, each part of a `-Wl,` list, a response file
   (`@FILE`) with the files its own words name, and a linker's `-filelist`
   with the files it lists, whether given alone, through `-Wl,` or through
   `-Xlinker`. The headers are too. The
   shim lists them by running the C compiler on the runtime with the flags
   `build --lib` uses for the profile, so a header reached only under one of
   those flags counts, at any depth. A word that names a program on `PATH`,
   as `cc` does here, is hashed and watched too. A compiler that a wrapper
   script picks itself is not. The shim passes its resolved path unless
   that path contains whitespace. In that case it passes the bare name on
   the same `PATH`, since the compiler splits `CC` at whitespace and does
   not parse quotes. The lookup assumes stable search directories during the
   build. Section 15i tests a two-argument wrapper found in a directory with
   spaces.

   `build --lib` makes the archive with `cc -r`, which copies in what it
   takes from a static library that `-l` in `CC` names. Those libraries are
   therefore in the key and watched.

   The directories that `CC` names for libraries (`-L`), headers (`-I`,
   `-isystem`, `-iquote`, `-idirafter`) and frameworks (`-F`,
   `-iframework`), and those in `CPATH` and `C_INCLUDE_PATH`, are watched as
   well, because a file added to an earlier one is taken instead of the file
   hashed before. So is the directory of a header that includes or tests for
   another in quotes, if no file of that name is beside it, and the
   directory of an absent header tested for by its full path. Cargo looks at
   every file under a watched directory, so a build whose target directory
   is under one runs the script every time.
   If one of them does not exist, the script runs on every build. It also
   does when a header is tested for through a macro, since its name is then
   not known. The compiler's built-in directories are not watched: the macOS
   SDK's hold about 17,000 files. Nor are the linker's own library
   directories. A header or library added to one of those is noticed the
   next time the script runs.

   Before a stored archive is reused, the shim checks that the headers and
   libraries it hashed for the key have not changed since, and stops if one
   has.

   The same run of the C compiler checks its struct layout. It asserts the
   size and alignment of every scalar a `@repr(C)` struct can hold, and a
   `CC` with an option such as `-fpack-struct=1` is refused. The shim also
   refuses a list of options that change how C functions are called, such
   as `-msoft-float` and `-mabi=`, in `CC` or in a response file it names.
   The list is `CALL_OPTIONS` in `toolchain.and`. A wrapper that adds such
   an option itself is not seen.

## Verification

Unless `--no-verify`, `package --for cargo` runs Cargo on a copy, offline,
before it writes the crate to `target/`. A crate that fails leaves the last
good one in place. Cargo runs without the caller's `ANDLANG_MANAGED`,
`ANDLANG_LAUNCH_MANIFEST` and `DOCS_RS`, since a build in either of those
modes links no archive and a crate that cannot link would pass.

- `cargo package --list` must list the generated files, plus only what
  Cargo adds itself (`Cargo.toml.orig`, `Cargo.lock`).
- `cargo package` builds the packaged crate as a registry would unpack it.
- `cargo test` in that unpacked copy runs the façade's link test. The test
  passes the address of every projected export through
  `std::hint::black_box`, so an optimized build keeps the references and
  still has to link them.
- `cargo doc` in that copy must produce the crate's documentation. Cargo
  puts it under a directory named for the target when the caller has chosen
  one, and the check looks there too.

Cargo missing is an error, exit 2, unless `--no-verify`.

The crate is written to `.staged-NAME-VERSION` beside its final directory.
Before replacement, the driver reads the existing `Cargo.toml` include list
and checks every entry. It refuses to replace an unlisted file, directory or
link, and says to move it away. `Cargo.lock` and a root `target/` are allowed,
and so are empty directories under `andlang/` and `andlang-deps/`, which the
managed loop can leave. The check runs before Cargo verification and again
before the old crate is renamed, so a file added in between is kept. Edits to
the generated files themselves are replaced.

The crate already there is renamed to `.replaced-NAME-VERSION`, the new one
is renamed into place, and the old one is deleted. If the second rename
fails, the old crate is renamed back. A run that is killed between the two
renames leaves no crate at the final path. The next `package --for cargo` of
that name and version puts the old one back once it has read the package's
files, before it checks the license, the exports or the crate. Package names
cannot start with a dot, so neither name can be another version's crate. An
old crate that cannot be deleted is renamed to `.undeleted-N-NAME-VERSION`
with a warning, so it does not stop the next replacement.

On a file system that ignores case, `1.0.0-rc` and `1.0.0-RC` name one
directory. Packaging one while the other is there is refused.

`--list` prints the names of the files the crate would have. It runs no
Cargo and writes nothing to the package.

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
"linked-libz-sys" = { package = "libz-sys", version = "1", features = ["static"] }
```

The consumer's Cargo resolves it with the rest of the program, so a crate
the program also uses is built once and shared. Nothing in the Rust façade
names the crate, so `src/lib.rs` links it for the Andlang archive with
`extern crate linked_libz_sys as _;`. The `linked-` key gives the crate a
name the exporter knows: a package can call its library something else, and
Cargo uses the key instead when it differs from the package name. Without
that line, rustc leaves the unused
crate out, and a program that names only the Andlang library fails to link
(`_crc32` undefined). The archive itself holds no Rust code, so its store
key does not change. The interface lists the crates under
`rust_dependencies`, and the README names them.

## Refused

- **An executable package.** `package --for cargo` exports a library.
- **A package with both `src/lib.and` and `src/main.and`.**
- **A package name or version that is not one path component.** Both are
  part of the output directory's name, which is replaced.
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
- a program, and a package with both `src/lib.and` and `src/main.and`, are
  refused.

Two negative controls fail these checks. With the façade narrowing a
`char` to a byte, `upper('😀')` came back as `\0`. With a `char` in a
struct or slice mirrored as Rust's `char`, the façade read `pub c: char`
and `&[char]`, and the consumer failed to compile.

Section 15c checks the sharing: a second consumer, with its own target
directory and Cargo home, takes the archive the first consumer's build
stored (`hit` with the same key), and both link the same archive by the
digest compiled into each.

Section 20 checks that a build whose inputs change while the compiler runs
is not published. A wrapper holds `build --lib` before the real compiler
runs, an input is edited, and the build is resumed: it fails naming the
changed source and stores nothing under the key computed from the old bytes.
Resuming after the edit gives the new answer, and restoring the input in a
fresh target directory builds rather than hitting, and a repeat in the same
target directory hits the entry just stored. A separate clean store builds
the same printed answer. Its archive bytes are not compared with the shared
store's, since separate stores do not yet produce the same archive bytes.
The wrapper holds again after the real compiler returns, and an edit at the
first barrier restored at the second publishes the original answer, built
not hit, on the static path and on the managed provider path. On the managed
path the validation covers the generated crate, so an edit to the crate's
`andlang/src/lib.and` is rejected. Section 20b refuses a Windows-style,
missing, or mis-cased manifest path in a staged crate, and a `provider`
entry with a `path` in a staged manifest. A registry provider without a path
remains valid. The re-read check also fails if the crate cannot be re-read
at all, with a message naming the package, rather than publishing from a
stale snapshot; a re-read that sees a different file set or a changed digest
names the first changed path.

These checks compare archives within one store. Separate stores do not
produce the same archive yet. On the pinned compiler, `andlang build --lib`
names the archive member after a temporary file containing its process id.
Its `cc -r` step also records that file's path and modification time in a
debug map. Three fresh stores built the same key into three different
archives, and the compiler alone gives different bytes when it writes the
same output path twice. The machine code is the same. The cache stays
correct because it keys on inputs, but two machines cannot compare
`ANDLANG_LIBRARY_DIGEST` values. This was [reported on compiler
#232](https://github.com/acoliver/andlang/issues/232#issuecomment-7810023293),
whose archive changes touch the same code. A check across two fresh stores
belongs here once a fixed compiler is pinned.

Section 15d uses `tests/cargo/export-deps`: a library of two files whose
dependency has a dependency of its own. The crate carries all three, each
with its license, with the paths rewritten and no machine path in any
file; Cargo verifies it; a Rust program passes `cargo check --offline`
and calls it; an edit two dependencies down reaches the next `cargo run`;
and a local Cargo dependency (one with a `path`) in the carried dependency
is refused, saying why.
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

Section 15i checks the rerun inputs directly, with plain Cargo and
incremental compilation on: a file added or removed under `andlang/src`
or under a carried dependency's source root reruns the build script
and changes the archive key in `andlang-build.txt`, an existing source
edited in place at the same path does the same, setting or clearing a
`CC_KEYED` variable such as `SOURCE_DATE_EPOCH` does the same, and an
unchanged build stays Fresh with no loop on the files the shim
writes. Each check starts from Fresh and uses an isolated environment
with `SOURCE_DATE_EPOCH` unset, and the original environment is
confirmed Fresh immediately before the in-place edit. A dereferenced,
independent copy of the standard library, warmed unedited, then
edited in place at the same path and named with `ANDLANG_STD_DIR`,
also reruns it and changes the key. So does a C compiler wrapper
replaced in place at the same path with the same `--version` output,
named by `CC` as a path. A PATH-only switch between two same-version
wrappers under one bare `CC` name also reruns it and changes the
key, and the build after that is Fresh again. A PATH-only switch
between two copies of the real compiler under one bare
`ANDLANG_COMPILER` name does the same, with the revision read from
beside the resolved copy. The replacement check also proves
the compiler runs the replacement, not only that the key
changes: the wrapper logs each compile it starts, and the
log appears after the replacement. The managed path has the
same check, requiring the provider to build and then hit
again. A stock Cargo control replaces an `ar` wrapper in
place at the same path, with `CC` unchanged, and requires
the build script to rerun, the archive key to change, the
wrapper to log the archive step, and the next build to be
Fresh again. The checks do not cover a content change with
a restored modification time, a higher-priority executable
newly introduced on an unchanged `PATH`, or a bare compiler
name whose revision file does not exist yet; see the limits
above.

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
- **The file list.** `cargo package --list` prints `andlang\src\lib.and`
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

### Producer and linker checks

Section 24 changes the original signature after the compiler parses
it. The crate must carry the same two-argument function its Rust
façade declares. The consumer-side check above refuses a changed
exported signature under the same C symbol, a changed struct
layout, or a stale façade before accepting a hit or publishing a
miss, using the same snapshot the archive is built from. Section 15g
changes the native field order and a Rust field type independently.
Section 32 checks an explicit library kind, a CRLF checkout and a changed
signature. Section 37 checks both a failed parser and an empty dump.
Section 42 holds the compiler while the JSON or Rust file changes.
Each change must stop publication. Restoring the file must build the
archive rather than find one in the store.

Section 25 uses a C compiler wrapper that fails when it sees an unrelated
caller variable. It fails when invoked directly but succeeds in the probes
and archive build. The test then replaces the wrapper without
changing its path, version output or `PATH`. The new wrapper names and
runs a different linker. Replacing that linker alone must rebuild the
archive, then leave Cargo Fresh. The wrapper digest participates in
the cached linker, target and search-directory probes as well as in
the archive identity.

### Further checks

Sections 58 to 69 each fail on the version before the fix they cover:

- 58: a struct named `r#final` that holds a pointer keeps its function
  `unsafe`.
- 59: `export=` inside a safety text is not read as an export.
- 60: the package name `../other` is refused, and the directory it would
  have replaced is kept.
- 61: four threads and a callback find one thread inside at most, in both
  modes.
- 62: a `CC` that packs structs or changes calls is refused.
- 63: an edit to a header included under `AND_COUNT_ALLOCS` rebuilds the
  archive.
- 64: a library with `@link("sqlite3")` links and passes verification.
- 65: a feature removed from the generated `Cargo.toml` is refused.
- 66: a module that imports `self.lib` builds in the crate.
- 67: both static and managed calls distinguish `self` from `andlang_c_self`
  and `_` from `andlang_c__`, even with parameters named after the façade's
  constants.
- 68: a crate that fails verification does not replace the last good one.
- 69: verification refuses a crate that cannot link even when the caller
  has `ANDLANG_MANAGED` or `DOCS_RS` set.

Sections 71 to 80 cover later fixes. Run against the driver from before
those fixes, every section fails. One check in section 75 passes there, as
noted below:

- 71: a struct named `crate`, parameters named `crate` and `crate_`, and an
  export named `andlang_table` compile in both modes.
- 72: a crate whose files cannot be deleted is still replaced, and every
  file is the one a first packaging writes. A crate left aside by a run cut
  short is put back with all its files.
- 73: packaging `0.1.0-rc.1` leaves the crate of `0.1.0-rc.1.stage` alone.
- 74: `cargo test --release` on a crate with an undefined symbol fails to
  link.
- 75: an edit to a header rebuilds the archive when the header is included
  under a define in `CC`, and when its name holds a `$`. A name with a space
  and a `#` is checked too, and already worked.
- 76: a dependency whose package is named `src` passes its `@link` library
  to Cargo.
- 77: `License.txt` becomes the crate's `license-file`.
- 78: a driver replaced at the same path runs the build script again in both
  modes, and sends `andlang cargo run` back to Cargo once.
- 79: the order of two dependencies in the manifest does not change any
  file of the crate.
- 80: a carried package's version or a skipped export that differs from the
  interface file is refused, and the README does not promise the symbol of
  a conditional export.

Section 92 covers the crate format, the `version` in
`andlang-interface.json`. The shim compares the façade with what it would
write itself, so it builds only crates of its own format. It refuses any
other in both modes, naming both formats and saying to install the
toolchain that made the crate or to make the crate again. The format is 3.
Format 1 had the library's root at `src/main.and`, and the loader in format
2 did not check the library's own interface ID. A change to the crate's
files, `build.rs`, the façade or the interface takes a new number.

Section 93 covers function pointers: an export that returns an Andlang
function or passes one to a callback is not projected, a callback that
returns a raw pointer makes the export `unsafe`, and a callback of plain
values leaves it safe. Section 59 also covers a safety text of two lines
whose first line reads like the end of the compiler's record.

Section 94 covers the `# Safe slices` heading: a slice function without it
is `unsafe`, one with it is safe, the words inside a sentence do not count,
and the heading does not cover another raw pointer in the same function.

Section 95 builds a program on two crates that export the same C name. The
shim links each archive whole (`static:+whole-archive`), so the linker
reports the duplicate symbol. Linked member by member, both façades called
one crate's function and the program printed `22 22` where it should have
printed `11 22`. Two crates with different C names still link and each
reaches its own library.

Sections 108 to 118 cover a third review. Each fails on the driver from
before its fix:

- 108: a doc comment on the same line as one item is not given to the next.
- 109: a function that takes a `char` inside a struct, a slice or a
  callback's result is `unsafe`, since Rust passes it as a `u32`.
- 110: a changed static library named with `-l` in `CC` changes the program.
- 111: files named `LICENSE[x]` and `example[1].and` are packaged, while
  `example1.and` and a `build.rs` added elsewhere in the crate are not.
- 112: a package with a hyphen in its name passes verification.
- 113: a Rust dependency whose library is not named after its package links.
- 114: a crate that cannot be deleted does not stop the next two packagings.
- 115: `--list` prints the file names and makes or changes no crate.
- 116: the C name `_` compiles in both modes, and an export named like one of
  the façade's constants is refused.
- 117: a compiler replaced behind a launcher in `CC` is run.
- 118: a header that changes after it was hashed stops the reuse of a stored
  archive.
- 124: parameters named like the façade's constants or a tuple struct compile
  in both modes, and the static program gets the right values.
- 125: a changed object in a `-filelist` changes the program, in each of the
  three ways to pass the list. It runs only on macOS.
- 126: a library or a header added to an earlier search directory is taken,
  and an unchanged search path builds nothing.
- 127: a `Cargo.toml` with another name, version, `links` or protocol is
  refused.
- 128: a version that differs only in case does not replace the other.
- 129: verification passes with `CARGO_BUILD_TARGET` set to the host.
- 133: a replaced archive that `@link` names is linked again, and an
  unchanged one builds nothing.
- 134: a struct with a callback that returns the same struct is packaged.
  Parameters `r#final` and `final_`, and a tuple struct named `code`,
  compile in both modes.
- 141: a function that returns a struct holding an Andlang function, fills
  one through a pointer or passes one to a callback is not projected. One
  that takes a struct of Rust's own functions is.
- 142: `u32` in place of `char` behind a pointer or in a callback no longer
  matches the interface, and the build is refused.
- 143: verification fails if Rust flags leave out the test that links every
  export.
- 144: version `x-0.1.0` of `one` is refused, since its directory would be
  that of `one-x` 0.1.0.
- 145: a replaced launcher in `ANDLANG` runs the build script again, and
  sends `andlang cargo run` back to Cargo once.
- 146: an interface whose `protocol` is not 1 is refused in both modes.
- 151: a private tuple field after a comment that ends in `pub` stays
  private. Structs named `std` and `lib`, a parameter named `_`, and `-> ()`
  on an export and a callback compile in both modes. `--list` refuses a
  version that packaging refuses.
- 163: a crate with user files is refused without changing its generated
  files; Cargo output is allowed, and stale sources are removed only when
  listed by the old manifest. The managed loop refuses an unlisted source.

The mutex was also run under ThreadSanitizer on Linux arm64, with the
library, the façade and Rust's standard library all instrumented. Two
threads made 200 calls each. In debug and release there was no report.
With the mutex bypassed, the same program reported races in `and_realloc`
(debug) and in the runtime's output code (debug and release). That run is
not part of the test suite.
