# andlang-build

The project toolchain for [Andlang](https://github.com/acoliver/andlang):
the command dispatcher, package manager, build driver, shared build store
and Cargo integration described in
[acoliver/andlang#18](https://github.com/acoliver/andlang/issues/18) and its
sub-issues #19 to #24. It is written in Andlang and builds with only a C
compiler.

Status: started. The compiler and its standard library live in the andlang
repository; this repository consumes a pinned revision of it.

## Build and test

```sh
git clone --recurse-submodules https://github.com/acoliver/andlang-build
cd andlang-build
scripts/test.sh
scripts/self-host.sh      # rebuild the compiler and the tools twice with andlang-build (#19)
scripts/first-result.sh   # the #18 first reviewable result, end to end
scripts/worktrees.sh 20   # 20 concurrent worktrees against one store (#20)
scripts/variants.sh       # the variant matrix: repositories, versions, flags, CPU, toolchain, environment (#20)
scripts/incremental.sh    # each edit built incrementally and from nothing, compared (#20)
scripts/faults.sh         # builds killed, blobs damaged, the store moved, sources edited mid-build (#20)
scripts/diskfull.sh       # a full disk under the store (#20); mounts a small volume
scripts/cli.sh            # the installed `andlang` against the compiler (#19)
scripts/cargo.sh          # an Andlang program linking a Rust crate (#21); needs cargo and rustc
scripts/install.sh PREFIX # install the toolchain: PREFIX/bin/andlang and PREFIX/lib/andlang
scripts/machine.sh        # the machine a run is on (docs/design/reference-machines.md)
```

`scripts/bootstrap.sh` compiles `third_party/andlang/bootstrap/andlang.c`
with `cc`, uses the result to build the pinned compiler into
`out/bin/andlang`, and checks it on hello world. No Rust, Cargo, Python or
network access is needed once the submodule is checked out. The one
exception is `scripts/cargo.sh`, which tests building Rust dependencies and
so needs Rust; a program without a `provider = "cargo"` dependency never
starts a Rust tool.
`scripts/andlang` runs that compiler from any directory.

## Rebuild the toolchain with itself

Run `env PATH=/usr/bin:/bin scripts/self-host.sh` after checking out the
submodule. CI runs this on Linux and macOS against the pin and, in the
daily job, against Andlang main. The check needs only the same tools as
the [C seed bootstrap](https://github.com/acoliver/andlang/blob/main/bootstrap/README.md)
and the system shell utilities.

The first installation comes from `scripts/install.sh`. In a temporary copy
of each source package, the installed dispatcher runs `andlang build
--release` with no path argument. This routes the build through
`andlang-build`. It builds the compiler, the build tool, the dispatcher and
`cargo-andlang` before replacing any of them. The rebuilt tools repeat the
entire build with an empty store.

Each generation builds and runs a Hello World package. The check compares
the C emitted by the two rebuilt compilers for all four packages byte
for byte, so differences in native linker metadata do not affect it.
All installations, lockfiles and build views used by the check are
temporary. To keep a development installation, use `scripts/install.sh PREFIX`.
Each install replaces `PREFIX` whole, so give it a directory of its own. An
install is refused if `PREFIX` holds anything the toolchain does not put
there, including an `andlang-NAME` extension; move such files out first.
Reinstalling keeps the installed lint parser and rules. Run
`scripts/install-lint.sh PREFIX` to add or update them.

## Layout

```
cmd/          executables: andlang (the dispatcher), andlang-build, cargo-andlang and distribute (release archives)
pkgs/         Andlang packages; each has its tests in pkgs/NAME/test
tests/        end-to-end checks: first-result (#18), worktrees and diskfull (#20), cli (#19)
scripts/      bootstrap, the compiler wrapper and the test runner
third_party/
  andlang/    pinned compiler, standard library and runtime (submodule)
docs/design/  store and driver designs
docs/results/ measured runs, indexed with their status per platform in docs/results/README.md
docs/notes/   working notes: CLI baseline, standard library requests, compiler gaps
```

| Package | Purpose | State |
|---|---|---|
| `sha256` | digests for store keys and blobs | done, NIST vectors |
| `sys` | files, metadata, directories, links, clones, locks, free space, clocks, cache directory, processes with cwd, env, redirection, groups, rusage: what std lacks (#25) | fs, time, dirs, processes done |
| `json` | action protocol, traces, machine-readable output | done; exact i64, ordered members |
| `toml` | `andlang.toml`: the TOML subset the manifest uses; anything else is a named error | done |
| `store` | shared store: immutable blobs by SHA-256, action results, one producer lock per action ([design](docs/design/store.md)) | blobs, results, locks, pins, LRU eviction, verify; checked with 20 concurrent worktrees |
| `build` | the driver over today's compiler: package graph, toolchain identity, emit-c, cc-compile and link actions, worktree views ([design](docs/design/build-v0.md)); Rust dependencies built by Cargo ([design](docs/design/cargo.md)) | v0 done; local and registry Cargo packages |

For a single local Cargo provider with build scripts or proc macros, the default
asks Cargo to check freshness on each build. Developers who have reviewed
the host code can [declare inputs and approve reuse](docs/design/cargo.md#reuse-after-reviewing-host-code).
The [measurements](docs/results/cargo-review.md) cover warm builds,
Andlang edits and the cost of a fresh Rust target on a miss.

## Compiler pin

`third_party/andlang` is pinned to a specific andlang commit. CI builds and
tests against that pin on every push, and once a day against andlang `main`
so language changes surface before the pin moves. Move the pin with:

```sh
git -C third_party/andlang fetch origin && git -C third_party/andlang checkout origin/main
scripts/test.sh && git commit -am "Pin andlang to $(git -C third_party/andlang rev-parse --short HEAD)"
```

When this project needs a standard library change, it goes to the andlang
repository as an issue or PR
([#25](https://github.com/acoliver/andlang/issues/25),
[#26](https://github.com/acoliver/andlang/issues/26)). Work does not wait for
it: until the change lands, the `sys` package carries its own binding, and
the pin can point at a branch containing the PR.

## Platforms

| Platform | Status |
|---|---|
| macOS arm64 | supported: every suite in CI, and a release package |
| Linux x86-64, dynamic glibc | supported: every suite in CI, and a release package |
| Linux arm64, dynamic glibc | supported: the package tests and process checks in CI, no release package |
| Windows x64, MinGW-w64 GCC | supported within the limits [below](#windows-x64), with its own CI job and a release package |
| Linux, linked statically (glibc or musl) | not tested in CI. Programs that use only `std` can be linked this way with `CC="cc -static"`. The toolchain's own programs cannot: they fail when they start a child process |
| macOS on Intel | undecided: not tested in CI ([#186](https://github.com/acoliver/andlang-build/issues/186)) |

## Windows x64

Use a fresh PowerShell 7.3+ session and 64-bit MinGW-w64 GCC. Start from a recursive checkout
on a local drive. The compiler, dispatcher and build driver are Andlang
packages. Only the initial compiler seed comes from checked-in C.

```powershell
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$src = "$pwd/third_party/andlang"
$prefix = "$pwd/out/windows"
$lib = "$prefix/lib/andlang"
New-Item -ItemType Directory -Force -Path "$prefix/bin", $lib
. ./scripts/release/compiler-layout.ps1
$layout = Set-CompilerLayoutEnv -Checkout $src
gcc -std=c11 -O1 -w -fno-strict-aliasing -fwrapv -ffp-contract=off '-Wa,-mbig-obj' '-Wl,--stack,33554432' "$src/bootstrap/windows.c" -o "$prefix/seed.exe"
$env:CC = 'gcc -Wl,--stack,33554432'
& "$prefix/seed.exe" build --release --error-format=short "$src/compiler" -o "$lib/compiler.exe"
& "$lib/compiler.exe" build --release cmd/andlang -o "$prefix/bin/andlang.exe"
& "$lib/compiler.exe" build --release cmd/andlang-build -o "$lib/andlang-build.exe"
Copy-Item -Recurse -Force $layout.StdDir,$layout.RuntimeDir "$lib/"
git -C $src rev-parse HEAD | Set-Content "$lib/compiler.rev"
Clear-CompilerLayoutEnv
Remove-Item Env:CC
$env:PATH = "$prefix/bin;$env:PATH"
andlang --version
Push-Location "$src/compiler"
andlang build --release
Pop-Location
```

This is a subset of the release archive, which also holds
`cargo-andlang.exe`. Keep the installed bin and lib directories together.
For pure Andlang packages run `andlang build` or `andlang run` inside the
package directory. Use a private cache under LOCALAPPDATA. Windows support
currently covers local paths in the system code page. MSVC, network shares,
Windows Cargo integration and process group cancellation are outside this
test.

## Build store location

The shared store (#20) defaults to the platform's per-user cache directory:

| Platform | Default |
|---|---|
| macOS | `~/Library/Caches/andlang` |
| Linux | `$XDG_CACHE_HOME/andlang`, or `~/.cache/andlang` |
| Windows | `%LOCALAPPDATA%\andlang` |

`--cache-dir`, then `ANDLANG_CACHE_DIR`, then `dir` in the `[store]` table
of `~/.config/andlang/config.toml` (`$XDG_CONFIG_HOME/andlang/config.toml`
if that is set to an absolute path, and on Windows
`%APPDATA%\andlang\config.toml`) override it, in that order.
`andlang-build cache status` says which one chose the store.
