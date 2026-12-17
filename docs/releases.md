# Native toolchain releases

The two repositories ship the same layout. A build of this project uses
the compiler submodule at the tagged or scheduled commit. A compiler
release uses its own source and pins both the reusable workflow and the
tool source to one reviewed commit here. Update those two hashes together.
Advance the compiler gitlink only after testing the new pair. Neither
workflow downloads previous binaries or starts a second workflow.

PR and manual runs only stage artifacts. Scheduled and tag runs also
stage artifacts until the repository variable `ANDLANG_RELEASES_ENABLED`
is set to `true`. Leave it unset while the pre-0.9 private sharing rule
applies. Publication needs a separate policy decision. GitHub prereleases
are public. No workflow changes that setting.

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
- the release run was the nightly schedule or a push of a `v` tag.

Both repositories belong to a user account, so no organization variable
can supply the value.

Every release run, including a dry run, uploads the platform archives as
Actions artifacts, which anyone signed in to GitHub can download from
these public repositories for 90 days. Whether that counts as sharing
before 0.9 is an open question, asked on
[#45](https://github.com/acoliver/andlang-build/issues/45#issuecomment-7681012984).

## Before publication is enabled

A review of the publisher found these. They matter only once publication
is on, and each must be fixed first:

- **The compiler repository needs its own publishing workflow.** It calls
  `release.yml` to build and verify, which now has no write job; a
  `workflow_run` workflow on its `main` would publish, as `publish.yml`
  does here.
- **Assets are public before they are checked.** `gh release create`
  publishes and then the remote bytes and tag are compared. Create a
  draft, check its assets and tag, then publish it. An interrupted upload
  leaves a draft that retries reject; resume only a draft for the same
  commits and digests.
- **The bundle is not bound to its commits.** Verification checks names
  and bytes. Two calls in one run share artifact names. Give artifacts
  unique names, and record each archive's digest with both commits.
- **The nightly skip trusts the index note,** and is decided before the
  publish lock. Check that the linked release exists before skipping,
  decide again under the lock, and put both commits in the nightly's name.
- **The offline tests** do not model first publication, a stable tag that
  succeeds, or state across retries.
- **Compatibility** is checked only on the build images. Define the
  oldest supported glibc, macOS and Windows toolchain, and test on them.

Once enabled, the 04:37 UTC run publishes a dated prerelease and updates
[the nightly index](https://github.com/acoliver/andlang-build/releases/tag/nightly).
A schedule still builds and verifies the packages when neither commit
changed. It skips publication if the nightly index already records that
compiler and tools pair. A version tag always follows the tag path.

The index links to the latest verified run by original UTC creation time
and run ID. A retry keeps the original date. The workflow resolves the
tag, checks the release state and downloads all four remote files to
compare the actual bytes with the verified bundle before moving the link.

Run `bash scripts/release/test.sh` on Linux with git and jq for offline
controls. It substitutes a local test double for GitHub. No token is needed.

## Cutting and checking a release

1. On the intended branch, align the versions in both command manifests
   and the dispatcher VERSION. Keep the tool protocol independent.
2. Select **Release → Run workflow** for that branch. This only uploads
   Actions artifacts. Check the Linux x86-64, macOS arm64 and Windows x64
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
