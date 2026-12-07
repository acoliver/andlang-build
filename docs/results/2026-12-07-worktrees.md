# Twenty concurrent worktrees, first run (2026-12-07)

The check is `tests/worktrees` (`scripts/worktrees.sh 20 RESULTS.json`), for
acoliver/andlang#20. It covers driver v0 (`docs/design/build-v0.md`): two
coarse actions per build, `emit-c` then `cc-link`.

## Setup

- **Repository:** one Git repository and 20 worktrees made with `git worktree add`.
- **Application:** an app, a library it depends on, and a copy of this
  repository's `json` package, which the library uses. Each build turns
  about 220 KB of generated C into a 69 KB executable.
- **Barrier start:** the builds in each round start together. Each waits on
  a barrier file, then runs `andlang-build build`.
- **Byte sampling:** every 20 ms, while builds run, the harness totals the
  allocated blocks of the store and every worktree's `target/`. Each
  hard-linked file is counted once.
- **Machine:** Apple M4 Max (16 cores, 128 GB), macOS 26.4, APFS. Single
  runs on a working machine, not reference-protocol numbers.

## Results

| Round | emit-c built | cc-link built | Wall | Peak | Settled |
|---|---:|---:|---:|---:|---:|
| 1. 20 identical worktrees, one empty shared store | 1 | 1 | 476 ms | 380 KiB | 380 KiB |
| 2. The same, one store per worktree | 20 | 20 | 1013 ms | 6080 KiB | 6080 KiB |
| 3. Warm, shared, views deleted first | 0 | 0 | 76 ms | 380 KiB | 380 KiB |
| 4. Each worktree makes a different private edit | 20 | 20 | 1024 ms | 6372 KiB | 6300 KiB |
| 5. Pairs of worktrees make the same edit | 10 | 10 | 604 ms | 9408 KiB | 9260 KiB |
| 6. Like 4, while `cache gc --max-bytes 1 --grace-seconds 0` runs in a loop | 20 | 20 | 1146 ms | 5164 KiB | 1444 KiB |

The settled sizes in rounds 4 and 5 include the earlier rounds' results,
because nothing was collected in between.

What each round asserts:

1. **Round 1.** Every build succeeds and each action runs exactly once.
   The other 19 builds wait on the producer lock and then reuse the
   result. Every worktree prints the expected answer, the store holds two
   blobs, and all 20 worktree executables are one file on disk.
2. **Round 2.** Each worktree runs both actions itself. That costs 16
   times the bytes of round 1 and about twice the wall time.
3. **Round 3.** Every action hits and the views are rebuilt from the
   store.
4. **Round 4.** Each worktree builds its own change and prints its own
   answer, and the store gains exactly two blobs per change: 296 KiB per
   divergent worktree, almost all of it generated C.
5. **Round 5.** Each distinct change is built once, and the second
   worktree of each pair waits for it.
6. **Round 6.** 137 collections ran during the round, each evicting
   everything it could. Every build still succeeded and printed its own
   answer.

After round 6, the check also runs two failure cases:

- **A killed build.** The check sends SIGKILL to a build while it runs an
  action. The next build of that worktree succeeds, so no lock is left
  held, and prints the new answer. Collection then removes the killed
  build's staging directory.
- **A corrupted executable.** The check flips one byte of the stored
  executable, keeping its size. `cache verify` names the blob and removes
  it. The next build reuses the C and rebuilds only the executable.

## Linux CI runner

The same check ran in GitHub Actions `ubuntu-latest` CI on commit b3ee97d.
Single run.

| Round | emit-c built | cc-link built | Wall | Peak | Settled |
|---|---:|---:|---:|---:|---:|
| 1. Identical, shared store | 1 | 1 | 3020 ms | 808 KiB | 808 KiB |
| 2. Identical, one store per worktree | 20 | 20 | 7332 ms | 10080 KiB | 10080 KiB |
| 3. Warm | 0 | 0 | 44 ms | 808 KiB | |
| 4. Divergent | 20 | 20 | 4881 ms | 9984 KiB | 9896 KiB |
| 5. Pairwise overlapping | 10 | 10 | 2390 ms | 14404 KiB | |
| 6. Divergent under repeated collection (453 runs) | 20 | 20 | 5383 ms | 8428 KiB | |

In round 1, 7 builds started after the single producer had finished, so
they record `hit` rather than `waited`. Each action was still built once.
The isolated stores took 12 times the bytes of the shared store. Every
expectation held, including the killed build and the corrupted blob.

## What the run found and changed

- **A race in collection.** Collection failed with `ENOENT` when a build
  removed a staging file while collection was scanning it. Collection now
  skips staging entries that vanish mid-scan.
- **Evictions during a build.** Collection could evict a blob between a
  build finding it and using it. A retry left one build out of 20 failing
  after three attempts. Builds now pin every blob they use with a hard link
  in their own staging directory, taken under the shared GC lock while the
  lookup is made. Collection leaves a staging directory alone while its
  process runs. No retries are needed.

## Repeat runs and limits

- **Repeat runs.** In three more runs every expectation held. Round 6 took
  1.1 to 1.2 s in two of them. In the third it took 7.4 s, with 1083
  collections in that time: the collection loop held the exclusive lock
  often enough to delay the builds' short shared steps. That loop is far
  more aggressive than any real use, but nothing yet limits how often
  collection runs.
- **No limit on concurrent compilers.** All 20 builds start their
  compilers at once. A jobserver for CPU and memory fairness is not built
  yet.
- **Disk exhaustion is not tested.** It needs a small dedicated volume.
- **The executable was not reproducible at the time.** On macOS a
  rebuilt executable differed in a few bytes, so round 2's 20 executables
  were 20 distinct files. Splitting compile from link fixed this later the
  same day: see the next section.

## After splitting compile from link (same day, same machine)

With three actions (`emit-c`, `cc-compile`, `link`) and debug information
independent of the build directory:

| Round | Each action built | Wall | Settled |
|---|---:|---:|---:|
| 1. Identical, shared store | 1 | 460 ms | 608 KiB |
| 2. Identical, one store per worktree | 20 | 939 ms | 10640 KiB (17x) |
| 3. Warm | 0 | 62 ms | 604 KiB |
| 4. Divergent | 20 | 862 ms | +524 KiB per worktree |
| 5. Pairwise overlapping | 10 | 523 ms | |
| 6. Divergent under repeated collection (126 runs) | 20 | 948 ms | |

Round 2 now asserts that all 20 isolated stores make the same executable
bytes as the shared store. Each change now also stores its object, which
raises the per-change cost from 296 to 524 KiB. After the corrupted
executable, only `link` reruns: the C and the object are reused.

## The compiler's own build through the store (same day)

`andlang-build build compiler` on a copy of the pinned `compiler/` (150
source files), with `emit-c --units` (acoliver/andlang#30) and parallel
unit compiles. M4 Max, on a machine with a load average of 18 to 31 from
other work, so these are indicative only.

| Build | emit-c | Compiles | Link | Total |
|---|---|---|---|---:|
| One unit, before `--units` | 1.3 s | 1 of 15.7 MB, 22.4 s | 0.07 s | 25.3 s |
| Cold, 169 units | 4.5 s | 169 built, 4.9 s | 0.20 s | 11.4 s |
| Warm, nothing changed | hit | 169 hit | hit | 0.05 s in the tool |
| Body edit in `driver.and`, four runs | 1.4 to 1.6 s | 1 built, 168 hit, 0.4 s | 0.13 to 0.15 s | 2.7 to 3.3 s |

Each body edit changed one unit, and the rebuilt compiler printed the
edited message. The store grew about 4.9 MB per edit: one unit's C, its
object, and the 4.5 MB executable. The compiler's own driver kept about
20 MB per version (#17).

`emit-c` reruns in full on every edit and is now most of the edit time.
That is what #3's interfaces and per-function checking address.

The 20-worktree check passed with three actions per build. Its wall times
on this run were about twice the earlier ones, at the load above, and are
not compared.

## Store size for the compiler's own builds

Same copy of `compiler/`, one store, measured with `du -sk`. Sizes do not
depend on machine load.

| After | Store | Added |
|---|---:|---:|
| Debug build, cold | 47.4 MiB | |
| Release build of the same source | 77.3 MiB | 29.9 MiB |
| 10 body edits in `driver.and`, debug | 124.8 MiB | 4.7 MiB each |
| 1 new function in `driver.and`, debug | 172.1 MiB | 47.3 MiB |

For comparison, the compiler's own `andlang build` cache was 46.8 MiB cold
and 94.1 MiB after the same 10 body edits, also about 4.7 MiB each. It
keeps a linked executable per version, as this store does. The store
adds sharing across directories, worktrees and concurrent builds, and a
size bound.

The new function cost a whole cold build because 160 of 169 units
changed. With the instance numbers in symbol names normalized, only 1
unit differs: generic instances are named by their index in the
compiler's function table, so a new declaration renames every later one.
Filed as acoliver/andlang#31.

At these sizes the default 10 GiB cap holds about 2,000 body edits of the
compiler, or about 200 declaration-adding edits until #31 is fixed.
