# Native toolchain releases

The two repositories ship the same layout. A build of this project uses
the compiler submodule at the tagged or scheduled commit. A compiler
release uses its own source and pins both the reusable workflow and the
tool source to one reviewed commit here. Update those two hashes together.
Advance the compiler gitlink only after testing the new pair. Neither
workflow downloads previous binaries or starts a second workflow.

PR runs, and manual runs on any branch but `main`, only stage artifacts.
Scheduled runs, manual runs on `main` and tag runs publish once the
repository variable `ANDLANG_RELEASES_ENABLED` is `true`. A manual run on
`main` is a nightly, exactly as the schedule makes one, for when a nightly
is wanted before the next scheduled run.
Nightly builds are published before 0.9
([#45](https://github.com/acoliver/andlang-build/issues/45)). GitHub
prereleases are public. No workflow changes that setting.

Two workflows divide the work. `release.yml` plans, builds, smoke-tests
and verifies, and has no job with write access, so a pull request, a
manual run or a read-only caller from the compiler repository can run all
of it. `publish.yml` runs when a Release run succeeds. GitHub always runs
a `workflow_run` workflow from the default branch, so its gate and
publisher are the reviewed code on `main`, whatever the release run
checked out. It reads the release run's plan as data, checks that the
plan is for the commit that run built, and publishes the run's verified
bundle.

The gate (`scripts/release/gate.sh`) is a step of the publishing job, so
a rerun decides again with the setting as it is then. It allows
publication only when all of these hold:

- the variable is exactly `true`, in lower case. GitHub expressions
  compare strings without regard to case, so the comparison is made in
  the script;
- the run is in `acoliver/andlang` or `acoliver/andlang-build`, so a fork
  never publishes;
- the release run was the nightly schedule, a manual run on `main`, or a
  push of a `v` tag. Only `main` is reviewed code, so a manual run on any
  other branch never publishes.

Both repositories belong to a user account, so no organization variable
can supply the value.

Every release run, including a dry run, uploads the platform archives as
Actions artifacts, which anyone signed in to GitHub can download from
these public repositories for 90 days.

## What the publisher checks

**The bundle is bound to its commits.** `verify.sh` writes
`manifest.json` beside `SHA256SUMS`: the compiler and tools commits and
each archive's SHA-256. The publisher checks the manifest against the
commits it was given before it starts and again on the downloaded copy.
Artifact names carry the project and build ID, and none is overwritten,
so two calls in one run cannot mix their files.

**Nothing is public until it has been checked.** The release is created
as a draft. Every asset is uploaded, downloaded again and compared byte
for byte with the verified bundle and manifest, and the tag is resolved
to its target, before the draft is published. A retry accepts an existing
release only for the same commits: a draft holding some of the expected
files (an interrupted upload) is completed and published, and a published
release holding all of them is left as it is so the index can still be
updated. Any other release, including a draft with a stale or foreign
file, stops the run for a person to inspect.

**The nightly skip is decided under the publish lock.** `publish.yml`
runs with concurrency group `publish`, and `publish.sh` makes the
decision there, not from the plan. A schedule publishes nothing when the
[nightly index](https://github.com/acoliver/andlang-build/releases/tag/nightly)
records the same compiler and tools pair and the release it links to
exists and is published. If that release is missing or still a draft,
the nightly is published again and the index repaired. The plan's
`unchanged` line is information only. A nightly's tag carries both
short commits, `nightly-DATE-gCOMPILER-tTOOLS`, so a tools change on the
same compiler gets its own release. A version tag always follows the tag
path and never touches the index.

The index links to the latest verified run by original UTC creation time
and run ID, and an index that already links a newer run is left alone. A
retry keeps the original date.

**Release notes.** The notes start with the compiler and tools commits.
For a version tag, a publishing workflow can set `NOTES_FILE` to a file
whose text follows them, such as the premises a compiler release still
assumes. An existing release with other notes stops the run. Nightlies
take no notes file.

**Compatibility floors.** `scripts/release/floors.conf` states the oldest
supported hosts: glibc 2.38 (Ubuntu 24.04, Debian 13) for Linux x86-64
and macOS 13.0 for arm64. 2.38 is what the `ubuntu-latest` image
produces; supporting Ubuntu 22.04 would need a build on an older image or
in a container. Windows records the MinGW-w64 GCC the archives were
linked with. `release.yml` builds macOS archives with
`MACOSX_DEPLOYMENT_TARGET` at the floor, and `floor.sh` reads the newest
`GLIBC_` symbol version every Linux ELF needs and the `LC_BUILD_VERSION`
minos of every Mach-O file, writes them to the run summary and fails the
run if either is above the floor. These are checks of what the
executables require, not runs on an old host. The first checked run
recorded glibc 2.38, macOS minos 13.0 and MinGW-w64 GCC 15.2.0.

The compiler repository still needs its own publishing workflow. It
calls `release.yml` to build and verify, which has no write job; a
`workflow_run` workflow on its `main` would publish, as `publish.yml`
does here.

Run `bash scripts/release/test.sh` on Linux with git and jq for offline
controls. It substitutes a local test double for GitHub. No token is needed.

## Cutting and checking a release

1. On the intended branch, align the versions in both command manifests
   and the dispatcher VERSION. Keep the tool protocol independent.
2. Select **Release → Run workflow** for that branch. On any branch but
   `main` this only uploads Actions artifacts; on `main` it also publishes
   a nightly, so cut a dry run from a release branch. Check the Linux x86-64, macOS arm64 and Windows x64
   packages and SHA256SUMS in the verified-release artifact. Each runner builds the C seed, builds the
   compiler and distribution program in Andlang, then uses the installed
   Andlang tools to rebuild all three executables twice with fresh stores.
   It compares generated C with an independent stage3 built by stage2
   and runs a project from the extracted archive.
3. Tag the tested commit, for example `git tag v0.9.0-rc.1 <commit>` and
   `git push origin v0.9.0-rc.1`. The numeric part must match the package.
   A maintenance branch works the same way. A tag needs this workflow in
   its commit. Scheduled builds use the default branch.
4. Rerun failed jobs for transient failures. All platforms and checksum
   verification must succeed before publication. A different published
   checksum or source pair stops the retry. Inspect any partial draft
   before retrying. Use a new version for changed sources.

## Installing

Download the archive for your platform and SHA256SUMS. Check it with
`sha256sum --ignore-missing -c SHA256SUMS` on Linux, `shasum -a 256` on macOS
or `Get-FileHash -Algorithm SHA256` in PowerShell. Extract the whole tree
and put its bin directory on PATH. Install a native cc and linker on
Unix or MinGW-w64 GCC on Windows. Run `andlang --version` and check the
compiler revision against README.txt. Pure Andlang packages need no Rust,
Cargo or previously installed Andlang.
