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

| Machine | Where | OS and architecture | Cores | Memory | C compiler | Load |
|---|---|---|---|---|---|---|
| GitHub `macos-latest` | CI, every PR and push to main | macOS on arm64, image `macos-26-arm64` | 3 | 7 GiB | Apple clang | the runner's own |
| GitHub `ubuntu-latest` | CI, every PR and push to main | Ubuntu on x86-64, image `ubuntu-26.04` | 4 | 16 GiB | GCC, Ubuntu's | the runner's own |
| The development Mac | by hand, before each PR | macOS 26.4 on Apple M4 Max | 16 | 128 GiB | Apple clang 17 | shared; 8 to 37 while measuring |
| The Linux container | by hand, before each PR | Debian 13 `rust:1` image, aarch64, in Docker on the development Mac | 16 | 8 GiB | GCC 14 (Debian) | the host's |

The CI rows give the runners' published sizes. `scripts/machine.sh`
prints the actual ones at the top of each job's log. The development Mac
is never idle, so its timings show scale only, and each PR states the
load average it was measured under.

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

CI runs every suite on both platforms, with the pinned compiler and
again with andlang `main`. So the 20-worktree gate runs complete on
every PR, not a reduced quick version. It takes about two minutes on a
runner. The CI runners are the reference machines for pass or fail. The
development Mac and the container are where the numbers in the design
notes come from.

## Unsupported, and published as such

- **Windows.** andlang-build does not build or run there. The store
  relies on hard links, `flock`, POSIX permissions and process groups,
  and the compiler's runtime is POSIX only. No Windows job runs.
- **Another target.** `build --target` is refused as an unknown option.
  The build is for the machine it runs on (`tests/variants` section 9).
- **Generated headers.** There are no generated actions yet, so no
  variant of one can be made (`tests/variants` section 9).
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
