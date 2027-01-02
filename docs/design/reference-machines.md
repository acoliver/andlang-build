# Reference machines

Acceptance test 5 of acoliver/andlang#20: "Demonstrate receipts and
measurements on Linux, macOS and Windows as support lands. Publish
unsupported cases. Run quick invariants in PR CI and the complete
20-worktree gate on documented reference machines."

Every job in CI starts with `scripts/machine.sh`, which prints the
machine it ran on: OS, CPU, cores, memory, C compiler, free space and
load. A measurement in this repository should be read with that
record.

## The machines

As `scripts/machine.sh` recorded them on 2026-12-12 (andlang-build #30):

| Machine | Where | OS and CPU | Cores | Memory | C compiler | Load average at start |
|---|---|---|---|---|---|---|
| GitHub `macos-latest` | CI, every PR and push to main | macOS 26.7.3, Apple M1 (Virtual), arm64 | 3 | 7 GiB | Apple clang 21.0.0 | 77 to 102 |
| GitHub `ubuntu-latest` | CI, every PR and push to main | Ubuntu 26.04.1, AMD EPYC 7763 or Intel Xeon 6975P-C, x86-64 | 4 | 15 GiB | GCC 15.2.0 | under 1 |
| The development Mac | by hand, before each PR | macOS 26.4, Apple M4 Max, arm64 | 16 | 128 GiB | Apple clang 17.0.0 | 8 to 37 while measuring |
| The Linux container | by hand, before each PR | Debian 13 (`rust:1` image), aarch64, Docker on the development Mac | 16 | 7 GiB | GCC 14.2.0 | the host's |

The runners change: the two Ubuntu jobs of one run got different CPUs,
and GitHub updates the images. So the table is a sample, and the record
at the top of each job's log is the one that applies to that job. The
macOS runner was heavily loaded when its jobs started, and neither the
development Mac nor the runners are ever idle. Timings in this
repository therefore show scale only, and each PR states the load it
was measured under.

## What runs where

| Suite | What it checks | CI macOS | CI Ubuntu | Dev Mac | Container |
|---|---|---|---|---|---|
| `scripts/test.sh` | every package's unit tests | yes | yes | yes | yes |
| `scripts/first-result.sh` | #18's first result, two checkouts, one store | yes | yes | yes | yes |
| `scripts/variants.sh` | #20 acceptance 1, the variant matrix | yes, 24 checks | yes, 20 (no SDK checks) | yes | yes |
| `scripts/incremental.sh` | #20 acceptance 2, incremental against clean | yes | yes | yes | yes |
| `scripts/worktrees.sh 20` | #20 acceptance 3, the complete 20-worktree gate | yes | yes | yes | yes |
| `scripts/faults.sh` | #20 acceptance 4, kills, damage, a moved store | yes | yes | yes | yes |
| `scripts/diskfull.sh` | #20 acceptance 3 and 4, a full disk | yes, a disk image | yes, a tmpfs | yes | only `--privileged` |
| `scripts/cli.sh` | #19, the installed `andlang` | yes | yes | yes | yes |
| `scripts/cargo.sh` | #21, Rust dependencies | yes | yes | yes | yes |

On Linux arm64 and Intel macOS, CI runs `scripts/test.sh` and the process
checks (`tests/process-env`) on GitHub's `ubuntu-24.04-arm` and
`macos-26-intel`, with the pinned compiler only. The other suites run on
Linux arm64 by hand, in the container. They do not run on Intel macOS.

CI runs every suite on both platforms in the table, with the pinned
compiler and again with andlang `main`. So the 20-worktree gate runs complete on
every PR, not a reduced quick version. In the run above it took 34
seconds on Ubuntu and 48 seconds on macOS, and the Cargo suite took 3 and
3.5 minutes. The CI runners are the reference machines for pass or fail. The
development Mac and the container are where the numbers in the design
notes come from.

## Windows x64

The native job uses MinGW-w64 GCC and local storage under LOCALAPPDATA.
It installs the tools in a directory whose name has a space, then
checks:

- pure Andlang builds, warm reuse, invalidation, a failing build's
  status, and rebuilding the compiler with the installed tools;
- a Cargo provider, the Cargo export and the managed edit loop, with
  Rust's GNU toolchain, including a managed program in a virtual
  Cargo workspace (`cargo.md`, `cargo-export.md`, `cargo-andlang.md`);
- a program with no Rust dependency, and a native member of a
  workspace whose other member uses Rust, built with no Rust tools on
  PATH (`cargo.md`);
- the installation moved to another directory, where `andlang --version`
  names the tools at their new place;
- a second checkout of the first package, built through the moved
  installation, which takes `emit-c`, `cc-compile` and `link` from the
  per-user store;
- `andlang run -- 'a b' 'c"d' '' 'x\y' 'tail\'` reaching the program as
  those five arguments, and a program's exit status 7 coming back as 7.

The POSIX Cargo suite itself, `tests/cargo`, still applies only to
Linux and macOS. Windows repeats some sections in PowerShell, below,
and `tests/faults`, `tests/incremental` and `tests/variants` also run
there as they are. The performance measurements above still apply
only to Linux and macOS.
Isolation between two users is by the store's place under each user's
LOCALAPPDATA (`store.md`). The job checks that a store elsewhere is
refused, and prints the default store's access rules. A second local
account builds with a store of its own, cannot write into the first
user's, and fails without changing it when pointed at it (`store.md`).

Eight checkouts with a Rust dependency then build at once against one
store: the same sources (Cargo builds once, and the others wait), eight at
once into each of ten new stores, eight different Rust edits, a repeat (all
hits), and eight more edits while `cache gc` evicts to 20 MB in a loop.
Every build must succeed and print its own result. This found two races
that only Windows has, both from replacing files by rename (`store.md`):
memos written by several builds at once, and results opened just as they
were published.

The Windows workflow runs `tests/faults`, `tests/incremental` and
`tests/variants` as they are, since their C compiler wrappers are C
programs they build with `CC`. `tests/faults` found that a Windows build's
bytes depended on how the store's path was spelled: the compiler ran in
the work directory as given, an 8.3 short name from `TEMP`, while the
debug path map named the long one (`store.md`).

It repeats sections of `tests/cargo`, which is a POSIX program, in
PowerShell:

| Step | `tests/cargo` sections | Checks | Found on Windows |
|---|---|---|---|
| Compare cold Cargo provider builds across independent stores | 7 and 11c | two archive comparisons and a configured `--cfg` | Windows object paths include the store directory. Cargo also gives dependencies outside the workspace different crate identities in each store (`cargo.md`). Native run pending. |
| What a Rust package reads that the key cannot cover | 8, 8b without the upward link, 9 | 11 | a library holding `CARGO_MANIFEST_DIR` was shared, because Cargo spells the directory with backslashes (`cargo.md`) |
| The dependency ledger, and a keyed C environment | 11f, `CPATH`, `rustup default` | 9 | Cargo's and rustup's homes were looked for under `HOME`, which Windows does not set (`cargo.md`) |
| Rust warnings, a Rust edit while Cargo runs, and Cargo's working files collected | 7b, 10, 13 | 10 | nothing |
| Two Rust packages in one program, and a reviewed proc macro | 11c without the store copies, 17, 18 | 16 | a reviewed result was never reused, because the library held its temporary build directory (`cargo.md`) |
| A parent's jobserver, a named semaphore | 11e, and `tests/cli` 10 | 5 | every build under Cargo or `make -j` failed, because the semaphore form of the jobserver was not read (`store.md`) |
| A function defined twice in a Rust library, and crates from the registry | 11b, 11d | 13 | the second build of a program with a registry crate failed, because a CRLF `Cargo.lock` was read as having no entries (`cargo.md`) |
| A program with no Rust dependency, and a native workspace member | 12, 12b | native-only trace, ledger, output and reuse with identical keys | [passed on Windows](https://github.com/acoliver/andlang-build/actions/runs/50716118458/job/156497568156) |
| The managed edit loop | part of 16 | private edit, held DLL, inherited version and lock edit | [passed on Windows](https://github.com/acoliver/andlang-build/actions/runs/50716118458/job/156497568156) |

Section 10 needs a `cargo` that edits a source while Cargo runs. On
Windows it is a small C program, built in the step, which passes its own
command line on to the real `cargo` so arguments with spaces arrive
unchanged. Sections of `tests/cargo` with no Windows step yet:

- 11, misuse reported;
- 15b to 15g, the export variants, and 16b, several managed libraries;
- the linked module and directory link in 16;
- 14, the twenty checkouts, which the eight-checkout step stands in for;
- 8b's link to the directory above, which needs privileges to create;
- the parts of 11c that count copies in the store;
- 11g, which is macOS only.

## Unsupported, and published as such

- **Another target.** `build --target` is refused as an unknown option.
  The build is for the machine it runs on (`tests/variants` section 9).
- **Generated headers.** Generated actions write Andlang packages only
  (`generated.md`), and the compiler cannot import a C header, so no
  variant of a generated header can be made (`tests/variants` section 9).
- **A crash of the whole machine.** Killing every build process is
  tested, but a power loss in the middle of a write is not, since it
  needs a VM. Blobs and results are synced and renamed into place, so a
  crash should leave the old file or the new one whole.
- **Checks and specializations inside the compiler.** These are not
  counted, because the compiler runs them inside its single emit-c
  action (`tests/incremental`).
- **macOS refusing to start a new program.** This happens occasionally
  under load and cannot be caused on demand. `run` and `test` retry it
  once when the kernel logs a refusal of that process. The retry itself
  is not tested end to end (`docs/notes/macos-exec-kills.md`).
