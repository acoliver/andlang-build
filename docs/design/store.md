# The shared build store, version 1

Status: draft, being implemented in `pkgs/store`. Follows D022 section 6 and
acoliver/andlang#20. Formats are versioned so they can change.

## Goals it must meet

- One store per user, shared by every checkout and worktree (#20 invariant 1).
- A result becomes visible only when it is complete; a crash at any point
  leaves no partial hit (#20 acceptance 4).
- One producer per action at a time, without a daemon and without holding a
  global lock while compiling (#20).
- Bounded size with eviction that never removes what a live build is using
  (#20, D022 section 6).

## Location

`--cache-dir`, then `ANDLANG_CACHE_DIR`, then the user setting, then the
platform cache directory (`sys.dirs.user_cache_dir`) plus `andlang`. The
store lives in `<root>/v1/`.

## Layout

```
<root>/v1/
  blobs/<aa>/<sha256>      immutable outputs, read-only, named by content
  actions/<aa>/<key>       action results: JSON manifest naming output blobs
  locks/<aa>/<key>         producer locks, one file per action key
  tmp/                     staging; same volume as blobs, so rename is atomic
  scratch/<name>/          a tool's own reusable working files (Cargo's
                           target directory), with <name>.lock beside it
```

`<aa>` is the first two hex digits, to keep directories small. Keys and
digests are lowercase SHA-256 hex.

## Blobs

Write to `tmp/` with exclusive creation, sync, then hard-link the temp file
to `blobs/<aa>/<digest>`. The link fails with EEXIST if another process
published the same bytes first, which is success: the content is identical
by construction. Remove the temp name either way. Blobs are made read-only
before they are linked, and nothing in the store writes to a blob again.

## Action results

An action key is the SHA-256 of a JSON description of the action, written
the same way every time: kind, tool identities, target, flags and the
digests of its declared inputs. The driver computes it; the store treats it as opaque.

A result is a JSON manifest:

```json
{"schema":1,"outputs":[{"name":"main.o","digest":"…","size":1234}],"stdout":"<digest>","created_ns":…}
```

It is written to `actions/<aa>/<key>` only after every blob it names
exists. A reader that finds a manifest therefore finds all of its blobs,
unless eviction or the OS removed them since; the reader checks, and treats
a missing blob as a miss (the cache directory can be purged by the OS on
macOS).

A manifest is written complete to staging and then hard-linked to its name
(`create_atomic_str`), never renamed there. It used to be renamed. On
Windows a file just renamed into place cannot be opened for a moment, while
the rename still holds it: a build looking the result up then failed with
access denied. A probe on the Windows runner opened 5000 files as soon as
each was published. Renamed ones were refused 12169 times before opening;
hard-linked ones never. A link also never replaces a file, so a manifest
already there is one the build found damaged, under the producer lock, and
it is removed first. Memos under `memo/` are published the same way: builds
race to write the same one outside any lock, and one already there with
the same text was written by another build. Renaming over one another build
had open failed on Windows too. A memo is named by its tool's path and
file identity, so one stays behind whenever a tool is replaced or a
checkout's copy of the compiler is deleted. Collection removes memos older
than a week (`MEMO_AGE_NS`). One still in use is made again by the next
build that needs it, by hashing the tool or asking it its version once.

## One producer per action

To produce action `K`, a process opens `locks/<aa>/<K>` and takes an
exclusive `flock`. The holder checks the index again (another producer may
have finished while it waited), runs the action, publishes, and releases.
Waiters block on the lock and then find the published result. `flock` is
released by the kernel when a process dies, so a crashed producer leaves no
stale lease to clean up; its staging files are removed by GC by age.

Different actions use different lock files, so 20 worktrees building
different things never wait on each other, and nothing holds a lock across
the whole store.

A lock file is made for every action ever produced, so collection removes
the ones nobody holds. On Unix it removes each while holding its lock. A
build may have opened that file before and be waiting on it; once it
holds the lock, it checks that the name still refers to the file it locked
(device and inode against `fstat`). If not, it opens the name again, which
makes a new file, so it cannot hold a lock alongside another build that
made one. Windows does not remove a file another process has open, so
there collection closes the file after checking it is free, and a removal
refused because a build opened it since leaves it. The store test
`collection_removes_lock_files_nobody_holds` makes a build wait on a lock
file that is then removed, and checks that it excludes this process once
it has the lock. Bucket directories stay, as a build may be about to
create a file in one.

## Location

`store.location.default_root` applies the precedence above. A relative
`--cache-dir` or `ANDLANG_CACHE_DIR` is made absolute against the working
directory once, so every process in a build uses the same path.

The user setting is one key:

```toml
# ~/.config/andlang/config.toml
[store]
dir = "/Volumes/fast/andlang-store"
```

- **The file** is `andlang/config.toml` in the user's configuration
  directory: `$XDG_CONFIG_HOME` if it is absolute, otherwise `~/.config`,
  on macOS as on Linux, where git and gh also look; `%APPDATA%` on Windows
  (`sys.dirs.config_dir_for`).
- **A relative `dir`** is taken relative to the file's directory, so it
  names the same store from every working directory. Like the other
  choices it is kept as written, with any `..`, because resolving `..`
  without the file system can be wrong across a symbolic link.
- **It is read only when it decides**, that is when neither `--cache-dir`
  nor `ANDLANG_CACHE_DIR` is set, so a broken file does not stop a build
  that names its store.
- **Mistakes fail the build.** An unknown table or key, a `dir` that is not
  a string or is empty, and a TOML error are reported with the file's path,
  so that a misspelled setting does not quietly leave the store where it
  was.
- **`cache status`** prints what chose the store: `--cache-dir`,
  `ANDLANG_CACHE_DIR`, the setting and its file, or the default for this
  user.

## One user per store

#20 asks to "isolate mutually untrusted users". Anyone who can write into
a store can publish a result for a key someone else will build, and so
choose the program that person runs. So `Store.open` (`store.private`)
checks the store before trusting cached results.

On Windows, the store must be below `%LOCALAPPDATA%` after resolving
links in both paths. An existing `v1` must be a directory. This relies
on the default Windows access rules for the user's local application
data, which grant access to that user, SYSTEM and Administrators.
The driver does not inspect or repair access control lists. Keep the
store out of shared directories, even inside that tree.

The `windows` workflow checks both halves. A store named in
`C:/Users/Public` is refused before anything is stored, and the message
names the user's `AppData/Local`. It also prints the default store's
access rules. On GitHub's runner on 15 December 2026, those were
`NT AUTHORITY\SYSTEM`, `BUILTIN\Administrators` and the runner's user,
each with full control, and no one else.

A second step runs as another local account, made for the job:

- its write into the first user's store is denied by Windows;
- with its own `LOCALAPPDATA`, it builds and runs with a store of its own,
  starting empty;
- pointed at the first user's store, by `ANDLANG_CACHE_DIR` or by an
  inherited `LOCALAPPDATA`, its build fails with status 2, and the first
  user's store has the same files afterwards.

The account's profile is not loaded in that session, so it has no
AppData. The step gives it a directory with the access rules one has:
inheritance off, full control for it, SYSTEM and Administrators.
`Start-Process -Credential` also passes the starting process's
environment along, `LOCALAPPDATA` and `TEMP` included, which is why the
inherited case exists. In that case the failure reads `create
C:\Users\runneradmin\AppData\Local/andlang: File exists (os error 17)`.
The runtime's recursive `mkdir` reports EEXIST when it cannot read
attributes of a directory that exists, rather than the access error.
That is reported to the compiler.

On Unix the driver makes these checks.

| Checked | Refused when |
|---|---|
| every directory above the store, with symbolic links resolved | it belongs to someone other than this user or root, or its group or every user can write to it, unless it is sticky like `/tmp`, where others cannot move what is not theirs |
| the store's directory and its `v1` | they belong to another user, or anyone else can write to them |
| the volume | it ignores ownership, as macOS external drives often do ("Owners: Disabled"), since every file then appears to belong to whoever looks |

A new store is created closed to everyone else (0700), so nothing inside
it can be reached by others, whatever the inner modes. A store made before
this check, readable by others (0755), is examined first. If nothing in it
belongs to another user or could be written by one, it is closed. Otherwise
it is refused, since a result could already have been planted, and the
message says to remove it, as it is only a cache.

Each refusal names the directory and the reason:

```
andlang-build: build store: the store at /tmp/st belongs to user 12345,
and this is user 0. Each user needs a store of their own, since anyone
who can write to one chooses the programs the others run. Use a store of
your own: the default, or one named with --cache-dir or ANDLANG_CACHE_DIR.
```

The default location is in the user's own cache directory, which passes.
Root is refused another user's store like anyone else, since that user
could choose what root runs. A store shared deliberately by a trusted
group is not supported. It would need a way to say whom to trust, and
nothing has asked for it yet.

Tested by:

- the store unit tests: a new store, an old readable store closed, a
  writable store, a writable directory inside an old one, a writable or
  sticky directory above, and another user's store, which needs root or
  `sudo -n` and so runs in the Linux container and on CI's Ubuntu runner;
- `tests/cli` section 13: a writable directory above refused and a sticky
  one accepted, and on macOS a disk image mounted with `-owners off`.

The disk-full suite now mounts its image with `-owners on`.

## Eviction (`store.gc`)

- **Recording use.** A lookup that hits sets the result's modification
  time to now, and a build that succeeds sets it again for every result it
  used. Eviction removes results in that order, oldest first. Without the
  second, a result a build looked up at its start counts as older than
  everything stored during the build. Under pressure with 20 checkouts
  waiting on one Cargo, that evicted the shared Andlang result while the C
  objects looked up after Cargo survived (`tests/cargo` section 14d).
- **Scratch areas.** A tool that keeps working files between builds gets a
  directory under `scratch/`, used by one process at a time under its lock.
  Its bytes count toward the cap with the blobs. Collection removes a whole
  area in its turn among the results, by last use: an area's last use is
  when its tool last took it (`NAME.holder`, which `lock_area` rewrites).
  An area in use is left alone. Cargo's target directory is the one user so
  far ([cargo.md](cargo.md)). Areas used to go first, before any result,
  on the reasoning that the tool can make them again. GPUI showed the cost
  of that: its Cargo graph has build scripts, so its result is never kept
  and the target directory is all a build can reuse. With the store 0.46 GB
  over a 6 GB cap, collection removed that 4.9 GB directory and no
  result, and the next build ran Cargo from cold ("Why these defaults").
- **Policy.** A byte cap on allocated blob bytes, a target percentage to
  evict down to once over the cap (so a store at its limit is not collected
  on every build), a free-space reserve for the filesystem, and a grace
  period.
- **What goes.** Damaged results always: ones whose text is not a
  result. A result collection cannot read is not known to be damaged, and
  stops collection with an error rather than being removed. Removing one
  as damaged, as collection did, could remove a good result another build
  was reading. Then results by least recent use
  until enough bytes are freed, with each blob removed once no remaining
  result names it. A result whose every blob is also linked elsewhere is
  skipped, because evicting it frees nothing: a worktree's view links it,
  or a running build has pinned it while it waits for a later step. With
  20 checkouts queued behind one Cargo, each build's Andlang result was
  otherwise the oldest in the store and was evicted while every build was
  still using it (`tests/cargo` section 14d). Once the last link is gone,
  such a result is evicted like any other. Blobs no result names go first,
  before any result or scratch area, once older than the grace period:
  nothing can use them. A producer that died before publishing leaves
  them, and so does a Cargo graph whose result is never kept, one archive
  per change to its Rust code. Staging left by a
  process that has ended goes first, before scratch and results, once older
  than the grace period.
- **Safety.** Collection holds `gc.lock` exclusively. A build holds it
  shared only for short steps, never while compiling: looking a result up
  and pinning its blobs; storing outputs, publishing the result and
  pinning them. A pin is a hard link from the build's own directory in
  `tmp/` to the blob, so collection can evict the blob from the store
  without taking it from a build that is using it. A build's directories
  in `tmp/` are named after its process id, and collection does not
  remove one whose process is still running. Once the process has ended,
  for example because it was killed, they go after the grace period. Builds
  create and remove staging entries without the lock, so collection skips
  entries that vanish while it scans.
- **Accounting.** Bytes are allocated blocks, counted once per blob.
  Staging (`tmp/`) counts toward the byte cap with the blobs and scratch,
  at the bytes no blob holds: a running build's pins are hard links to
  blobs and add nothing, and a file hard-linked twice within staging, as
  Cargo links its outputs, counts once. A running build's staging cannot
  be collected until the build ends; a shortfall names its process. A blob
  also hard-linked from a worktree view is reported as shared; removing the
  store's name for it frees nothing until the view goes, and the report
  says so (`still_linked_bytes`).
- **Preview.** A dry run reports the same numbers and removes nothing.

## Job slots

The store holds `slots/0` to `slots/N-1`. `N` is `ANDLANG_JOBS`, or the
number of processors. A build takes a slot, an exclusive `flock` on one of
those files, before it runs the compiler, a C compile or a link, and
releases it when the tool exits. Every build sharing the store draws from
the same slots, so at most `N` tools run at once across all of them, as with
make's jobserver. Cargo draws from them too: a build holds as many slots as
it can take and gives Cargo `-j` that number, or passes on a parent's
jobserver (`cargo.md`, "Cargo's working files"). There is no server, and no token to return: the kernel
releases a dead process's locks. Results found in the store need no slot.
The 20-worktree check runs 20 divergent builds with `ANDLANG_JOBS=4` and a
C compiler wrapper that logs each run, and asserts that no more than 4 ran
at once.

Builds that share a store should agree on `N`. A build with a larger `N`
can also use the extra slot files, so the bound is the largest `N` in use.

**A build inside a build.** A generator, or a Cargo build script, may run
`andlang build` itself, in the same store. Its parent holds a slot while
it runs, and with `N = 1` that was the only one, so the inner build waited
for its own parent and neither finished. A build now lends the slot its
tool holds: the tool's environment gets `ANDLANG_JOB_SLOT`, naming
`slots/K.lent` beside the held `slots/K`, and a build in that store takes
that file before the shared ones. The parent does nothing else on that
slot while it waits for its tool, so the bound holds, as a make job's
children run on its implicit token. A build in another store ignores the
variable. `tests/cli` section 17 runs such a generator under
`ANDLANG_JOBS=1`, with a deadline.

Every file the toolchain opens is close-on-exec. Before that, each tool a
build started inherited the slot and producer-lock descriptors of the jobs
already running, and held those locks until it exited, long after their
owners had released them. A C compile probed mid-build held 9 slot files
and 9 producer locks belonging to other jobs. On the compiler's 171 units
with 16 slots, cold builds alternated with and without the fix averaged
14.6 and 13.4 compiles at once with it, against 7.6 and 8.3 without. The
machine was loaded, so wall times varied too much to compare.

### A parent's jobserver

Under `make -jN`, or as a Cargo build script, andlang-build also takes
tokens from the parent's jobserver (`pkgs/build/src/jobserver.and`), so
its compiles count against the parent's N as well as the store's slots.
It reads `CARGO_MAKEFLAGS`, then `MAKEFLAGS`, and understands
`--jobserver-auth=R,W`, the older `--jobserver-fds=R,W`, and
`--jobserver-auth=fifo:PATH`. On Windows the jobserver is a named
semaphore, `--jobserver-auth=NAME`, and a token is a unit of its count.
Cargo names one `__rust_jobserver_semaphore_N` for a build script, in both
spellings. Until this was read, every build under Cargo or `make -j` on
Windows failed with status 2 (`cannot read the jobserver`).

- **Tokens:** the first compile running needs no token. Each further one
  holds a token, and returns the byte it read when the compile ends. There
  are two exceptions, and in both the number of tokens stays right. If a
  helper (below) took a token but could not report its value, the last byte
  read goes back in its place, or `+` if there was none. The same byte is
  lent at the end of a pass, and the helper's own is not returned then.
  Tokens taken for jobs that turned out not to need them go back at the end
  of the same pass.
- **Not blocking:** a named pipe is opened once, non-blocking, and tokens
  are read from and returned to that open file, whatever is at its path
  later. Inherited descriptors share their blocking mode with the parent,
  so for them, and for a semaphore, a helper process
  (`andlang-build __jobserver-take`) takes one token, unbuffered, and
  reports it on exit. Its status says that it took one, and its output the
  token's value; if the value cannot be written, as on a full disk, the
  token still counts. The build polls it like any other child. A helper is
  not killed while tokens can be returned, since one killed between its
  read and its report would lose the token for the whole make.
- **Finishing:** with `make -j2` and two builds, make holds its only token
  itself to run the second build, so a waiting helper never gets one. A
  pass that has finished runs nothing, so its own implicit job is free; it
  lends one token to the pipe and then waits for its helper, whose token
  repays the loan. If the helper fails instead, the build takes a token
  back itself and reports the failure. A helper that something else killed
  may or may not have taken one, so then the build takes none. The same holds
  if waiting for the helper fails: the build reports that, and on Windows
  ends the helper first. If no token can be lent, because the pipe to return
  them on is broken, the build ends its helper, which would otherwise outlive
  it and take one more.
- **Signals:** a signal that ended the build at once would lose the tokens
  it holds, and leave a helper that takes one more. So while it runs tools
  under a jobserver, the build blocks SIGTERM, SIGINT and SIGHUP and asks on
  each pass whether one has arrived. If so it starts nothing more, sends
  SIGTERM to the tools it is running and waits for them, and returns its
  tokens and settles its helper as after an error. It then unblocks the
  signal, which ends it. A signal its caller ignores stays ignored. Tools
  start with the caller's signal mask. A helper starts with the three
  blocked, so one sent to the whole process group cannot end it between its
  read and its report. This has limits. SIGKILL still loses tokens. Only the
  process the build started is sent SIGTERM, so a program run by a `CC`
  script may outlive it. Cargo takes tokens itself while it builds a Rust
  dependency, and that time is not covered.
- **Not passed down:** make passes the descriptors only to recipes it knows
  run make, such as lines starting with `+`. If they are not open, or are
  not pipes because the recipe opened something else at those numbers, or
  cannot be read or written, andlang-build says so and runs one tool at a
  time, as make itself does.

`tests/cli` checks these:

| Case | Result |
|---|---|
| Two builds under `make -j3` | at most 3 compiles at once |
| Two builds under `make -j2` | both finish, with 2 at once |
| Two tokens in a named pipe, two builds in a row | 3 at once both times, so no token was lost |
| Descriptors not open | 1 at a time, with a note |
| Descriptors that are an ordinary file | 1 at a time, with a note, and the file is not written |
| A descriptor to return tokens on that is open only for reading | 1 at a time, with a note, and no token is taken |
| An ordinary file put at the named pipe's path during a build | the file is neither read nor written, and the token goes back to the pipe |
| The pipe's last writer goes during a build | the build fails after its running compiles end |
| A compile fails and its token cannot be returned | both errors are reported, and no helper is left |
| A helper takes a token and cannot write its value | its status still says it took one |
| SIGTERM or SIGHUP to the build alone, or SIGTERM or SIGINT to its process group, during two compiles | the build ends by that signal, the token is back in the pipe, and no compile or helper is left |
| SIGHUP that the caller ignores, during two compiles | the build goes on and succeeds |

A unit test in `pkgs/build/test` has a helper fail after the loan and
expects no token left in the pipe.

The `-j2` check fails, by timing out, without the loan. The named-pipe
check fails with a buffered read, which took both tokens and reported one.

The Windows job checks the semaphore, with a program of 11 C units and
how many compiles the trace shows running at once:

| Case | Result |
|---|---|
| A semaphore with two units, two builds in a row | 3 at once both times, and both units free after |
| A semaphore with none | 1 at a time, no deadlock, none free after |
| A semaphore that cannot be opened | 1 at a time, with a note |
| `andlang build` in a Cargo build script | built, under Cargo's own semaphore |

### Memory

Slots bound how many tools run, so memory is bounded by `N` times the
largest tool's peak. Each built action records its CPU time and peak
resident memory, from `wait4`, in `build.json`. `--timings` reports the
largest per phase and the most that tools running at once could have held.

On the compiler itself (171 units, debug and release, M4 Max), the
measured peaks were:

| Tool | Peak resident memory |
|---|---|
| `emit-c` | 154 MiB |
| `cc` per unit | median 68 MiB, 90th percentile 80 MiB, max 117 MiB |
| link | 75 MiB |

The most held at once was about 1.2 GiB. With 16 slots the worst case is
16 × 154 MiB, about 2.4 GiB, however many worktrees build. That does not
justify a separate memory budget yet, so there is none. A budget becomes
worth building when a tool's peak times `N` approaches the memory
available. Larger programs or LLVM code generation could get there, and
`build.json` will show it.

## Collection after a build

After a successful build, the build collects the store with the default
policy if no process has collected it in the last 5 minutes (the
modification time of `gc.last`). It only tries the GC lock without
waiting: if another collection is running or a build is publishing, it
skips. A build never waits for collection, and a collection failure does
not fail the build. `cache gc` still collects on demand.

## A full disk

`tests/diskfull` (`scripts/diskfull.sh`) puts the store on a 32 MiB volume
made for the test: a disk image on macOS, a tmpfs on Linux. It fills the
volume to 16, 96, 160, 224, 288, 352 and 416 KiB free and builds a change
each time. At the lower levels the build fails in the compiler's own
output or while storing a blob; at the higher ones it fits. After each,
`cache verify` must find every blob intact, and once the filler is removed
the next build must succeed, print the new value, find no damaged result
and leave no staging files. The first run found that a blob whose copy
into the store failed left its partial staging file behind; `put_file`
and `put_bytes` now remove it.

**HFS+ can refuse new files with space free.** The section below failed
twice in CI on macOS, each time with ENOSPC right after collecting. The
second run recorded the free space: 200,704 bytes before, 905,216
freed, 1,146,880 after collecting, and still 1,146,880 after the build
failed creating its first work directory, so it had written nothing.
A shell reproduction on the same kind of image explains it: fill a fresh 32 MiB
HFS+ image to 16 KiB free over many small files, delete a third of them,
and `mkdir`, `touch` and new files fail after about 1,000 new
directories with 1,636 KiB still free. Deleting whole directories, which
frees catalog records, lets them succeed again. The catalog B-tree had
to grow and could not use the scattered pieces freed. The reserve counts
bytes, so on HFS+ it cannot promise that a new file fits; the build then
fails saying the disk is full. The test
volume is made with a 1 MiB catalog clump, so its catalog never grows
and the test measures data space; with that, the same reproduction made
2,000 directories without a failure.

## Collection before a build

If the store's filesystem has less free space than the reserve when a
build starts, the build collects first, waiting for the GC lock, so that
it has room. The disk check covers this: with results from earlier
changes in the store and the volume filled to 16 KiB free, a level at
which builds fail, a build with a 1 MiB reserve evicts the oldest
results and succeeds.

A reserve that emptying the store would not restore is held by other
files on the volume. Collection then evicts nothing for it, since every
build would evict every result and rebuild it while the volume stayed
under the reserve. The byte and entry caps still apply. The shortfall
names the files outside the store and says to free space there or lower
`ANDLANG_CACHE_MIN_FREE_BYTES`, and `cache gc --strict` fails. Before
this, a 32 MiB volume under the default 1 GiB reserve evicted every
result on every build while freeing nothing, since the blobs were
younger than the grace period, and reported a shortfall held by nothing.

## Policy settings

| Setting | Flag (`cache gc`) | Environment | Default |
|---|---|---|---|
| Byte cap on blobs | `--max-bytes` | `ANDLANG_CACHE_MAX_BYTES` | 10 GiB |
| Entry cap on results | `--max-entries` | `ANDLANG_CACHE_MAX_ENTRIES` | 50,000 |
| Free space to keep | | `ANDLANG_CACHE_MIN_FREE_BYTES` | 1 GiB |
| Grace period | `--grace-seconds` | `ANDLANG_CACHE_GRACE_SECONDS` | 1 hour |
| Job slots | | `ANDLANG_JOBS` | processors |

The flags apply to `cache gc` only, and override the environment there. A
build reads the environment, so `build --max-bytes` is refused rather than
ignored. A malformed value is an error.

Each cap is collected down to 80% of itself. The entry cap counts results,
not bytes: many small results each cost an index entry and the files they
name, which the byte cap does not see. Past it, the least recently used
results are evicted even if their blobs are linked by a view and free no
bytes. Collection after a build runs at most every 5 minutes.

### Why these defaults

The defaults were proposed from the measurements below and accepted in
acoliver/andlang#20 ([proposal](https://github.com/acoliver/andlang/issues/20#issuecomment-7850221275),
[decision](https://github.com/acoliver/andlang/issues/20#issuecomment-7893012900)).
One fresh store, on a macOS arm64 machine with 16 cores that was also
running other work (load average 18 to 19 throughout), with the toolchain installed from
andlang-build's main and the compiler pinned at `827bcbf6`. Each line is
`cache status` after the step:

| Step | Results | Blob bytes | Added by the step |
|---|---:|---:|---|
| compiler, debug, cold (42 s) | 189 | 56,389,632 | 189 results, 56.4 MB |
| compiler, release, cold (39 s) | 378 | 91,594,752 | 189 results, 35.2 MB |
| 5 body edits in `main.and`, debug | 393 | 118,280,192 | 3 results and 5.34 MB each |
| 5 body edits in `check_body.and`, debug | 408 | 146,358,272 | 3 results and 5.62 MB each |
| andlang-build, debug, cold (7 s) | 476 | 171,388,928 | 68 results, 25.0 MB |
| Cargo fixture (glue and memchr), cold | 480 | 192,221,184 | 4 results, 20.8 MB, plus 41 MB of Cargo scratch |

A body edit adds three results: emit-c, the one changed C unit and the
link, and almost all of its bytes are the new program.

| Setting | Why |
|---|---|
| Byte cap, 10 GiB | About 1,900 debug edits of the compiler at 5.4 MB each, or about 180 cold debug builds of it: at 100 edits a day, two to three weeks of history |
| Entry cap, 50,000 | About 16,000 edits at 3 results each. For these workloads the byte cap binds first, at about 26,000 results of the measured average size (400 KB); the entry cap is for stores of many small results |
| Free-space reserve, 1 GiB | About 10 times the largest single build measured, the compiler's cold debug build plus the Cargo fixture with its scratch |
| Grace period, 1 hour | It protects only blobs stored but not yet published, which go in at the end of an action; the longest action measured took under a minute |
| Collection after a build, every 5 minutes at most | A collection scans the whole store, which is cheap at these sizes |

These are single runs on a working machine, not reference-protocol
measurements. Not measured, and able to change them:

- a large Rust graph's Cargo scratch. GPUI's target directory is the next
  measurement, and the byte cap is to be looked at again when it exists,
  as it could argue for a larger cap or a separate cap for scratch;
- stores shared by many worktrees over weeks;
- check-only stores, for the entry cap;
- Linux and Windows.

A cap relative to the volume's size was considered and is not needed now.

**GPUI.** An Andlang program whose Cargo package depends on GPUI
`c67328ab` with `test-support`, locked by personal-agent `183601b` (676
packages), built through `andlang build` in a fresh store on the same
machine (load average 27 to 46), with Rust 1.99.1:

| Step | Cargo | Stored | Cargo's target directory after |
|---|---:|---|---:|
| debug, cold | 757 s | archive 534 MB, program 124 MB | 3.54 GB |
| a private edit to the Rust function | 4 s | a new archive, 534 MB, and program, 124 MB | 3.53 GB |
| release, cold | 1,233 s | archive 71 MB, program 28 MB | 4.91 GB |
| an edit to the Andlang side, debug | 4 s | program, 124 MB | 4.91 GB |

The graph has 54 build scripts and 37 proc macros, so the Cargo result is
never kept (`cargo.md`, "Ordinary fallback"): Cargo runs on every build
and its target directory is the only thing reused. Each Andlang edit
stores the whole debug program again, 124 MB, and an edit to the Rust side
also a new archive, which no result names and which collection takes
before anything else once older than the grace period. So a 10 GiB store holding this program's debug and
release target directories has room for about 45 debug programs, a
fortieth of the compiler's history. That is enough to work in, provided
collection takes old programs before the target directory, which is why
areas are now collected by last use. Whether 10 GiB stays the default is
on #20.

On this store, at 5.03 GB (1.55 GB of blobs, 3.48 GB of Cargo's target
directory), a collection to a 5 GB cap removed the target directory and
1.15 GB of unnamed archives before these changes. The next debug build
then spent 805 s rebuilding it. With them, the same collection removes the
unnamed archives alone, which are enough, and evicts nothing.

## Hard limits, restored limits and outside writers

acoliver/andlang#20 asks to distinguish enforceable hard limits from
monitored external writers, and to refuse an unsupported strict mode.
`cache status` prints both after the store's usage.

| Limit | How it is held |
|---|---|
| Job slots | Hard: a tool runs only while it holds one of the N slot files |
| Byte and entry caps | The byte cap covers blobs, scratch and staging together. Restored by collection: after a successful build at most every 5 minutes, before a build under the reserve, and by `cache gc`. A build's writes are not checked against them, so a store can be over its caps between collections |
| Free-space reserve | Checked before a build starts, collecting if free space is under it |
| Grace period | Not a limit: collection keeps unnamed blobs and staging younger than it, which is one reason a collection can fall short |

Producer lock files and tool memos are not under the caps, which count
bytes and results. Each collection removes the lock files nobody holds and
the memos older than a week.

Writers the caps do not cover:

- **In each checkout,** removed by `clean`: program and dSYM views, which
  are copies when the store is on another volume, and generated packages,
  docs and packages.
- **Other tools:** Cargo's target directory grows while Cargo runs and is
  counted as scratch once it exits. Cargo's home is not counted; `ledger`
  reports what a program's registry crates use there. RUSTUP_HOME, TMPDIR
  (C compilers' temporary files, `package --for cargo` checks), build
  scripts, proc macros, generators and `andlang cargo`'s own target
  directory are not measured.

**Strict mode** is `--strict` or `ANDLANG_CACHE_STRICT=1` (`0` or unset is
off; anything else is an error). `cache gc --strict` exits 1 if the store
is still over its limits after collection, naming what holds the space.
Every command that builds, and `andlang cargo`, refuses strict mode with
status 2 before it opens the store, because the tool cannot keep a store
within its caps while a build writes. Commands that write nothing to the
store (`tree`, `why`, `metadata`, `cache status` and the like) ignore the
variable; `--strict` on them is a usage error.

A strict build is not offered, by decision. It could only collect before
the build, as the reserve already makes it, and collect after it and fail
if the store were still short. A script gets that today from
`andlang build && andlang cache gc --strict`, which says what it checks.
Under the name of a strict build, the same check would claim more than
the tool holds to: the build's own writes, the C compilers' temporary
files and everything Cargo writes would still go unchecked while it ran.
Strict building becomes worth offering if writes can be checked as they
happen, which needs reservations.

## When live work does not fit

Some of the store cannot be freed yet:

- a scratch area a tool holds, named with the process that locked it
  (`lock_area` writes its id beside the lock);
- the staging of a running build, named with its process;
- results whose blobs a running build has pinned, named with the builds'
  processes, since they are free once those builds end;
- results whose blobs are linked by checkouts' views, which `clean` frees;
- blobs no result names that are younger than the grace period, which a
  build may be about to publish, including the blobs of results this
  collection just evicted;
- blobs removed from the store whose space a view still holds through a
  hard link;
- files outside the store, when the free-space reserve is more than
  emptying the store would restore.

When collection cannot reach the cap or the reserve, it frees what it may
and then says how far short it fell and what holds the rest, largest
first. `cache gc`, and the collections a build runs, print it:

```
44256 bytes more could not be freed; held by:
  45056 bytes: 1 results whose blobs are linked by checkouts' views; cleaning those checkouts frees them
```

The space stays in use until its holders finish, their checkouts are
cleaned (`clean`), or the grace period passes (`--grace-seconds 0` for a
collection that does not wait). Collection never takes it from them. Two
store unit tests cover every kind of holder. Until #36 the last two kinds
were not named, so a collection could report a shortfall held by nothing.

A finishing build marks the results it used before it releases its pins
(#28). Before that change, a result it had just used looked unpinned and
old for a moment: under a cap, the first thing to evict.

### Reservations

#20 asks to "use reservations, protect active work and report owners when
live work cannot fit". The free-space reserve, which collection restores
before every build, is the reservation; when a write still fails, the
build says the disk is full and collection names what holds the space, as
above. Decided in acoliver/andlang#20
([question](https://github.com/acoliver/andlang/issues/20#issuecomment-7640802147),
[decision](https://github.com/acoliver/andlang/issues/20#issuecomment-7893012900)).

The other way considered was to reserve, before each action, the size the
same action's outputs had last time, from the trace, and to fail early
with the holders named. It was not taken. An action whose shape changes,
a first build or a program split into more C units, would reserve the
wrong amount, and a write that failed anyway would still need the
handling above. If a real workload starts failing builds midway, this is
to be reopened with that workload's numbers.

## Verification (`cache verify`)

A lookup checks that a result's blobs exist and have the recorded sizes. It
does not rehash them, so a blob changed in place with its size kept would
still be used. `cache verify` rehashes every blob under the exclusive lock
and removes those that no longer match their name. The results that named
them then read as damaged, and the next build remakes them.

The store does not know which outputs an action should have, so each
action checks that itself. A result whose outputs are not the ones the
action writes, by name and order, is damaged like any other: the action
runs again and its result replaces the stored one. A generated package's
sources vary, so there the check is for a manifest, at least one source,
and nothing else.

## Still to design

- Job slots and collection for the libraries that `cargo-shim` and
  `andlang cargo` build. They use the store's locks and results, but take
  no slot and do not start a collection. A parent build may hold every slot
  while Cargo runs the shim, so a shim that waited for one could wait
  forever.
- Whether 10 GiB stays the byte cap, given the GPUI measurement ("Why
  these defaults").
- Reservations made before each action, if a real workload's builds start
  failing midway ("Reservations").

## The variant matrix (`tests/variants`)

Acceptance test 1 of #20, run in CI on macOS and Ubuntu
(`scripts/variants.sh`), and on Windows with MinGW-w64 gcc, the default
C compiler there, where the SDK rows are left out. A key names the C
command unless it is `cc`, so the CPU variant is explained as
`cc_command: added` where the default is `cc`, and as `was gcc, now gcc
-march=native` on Windows. One store serves two git repositories that hold
the same program, with a library dependency, at different depths.

- **Two repositories:** the second build is all hits with the same keys,
  and both programs are one file, the store's (one inode, three links).
- **Unrelated inputs stay hits:** a README, a file outside `src`, a source
  rewritten with the same bytes, and two unrelated variables.
- **A second version of the library** (0.2.0, another private value)
  rebuilds what depends on it. `explain` names its manifest and source.
  The first repository, still on 0.1.0, stays all hits, and reverting is a
  hit.
- **Each variant** is built against the base, explained, and reverted to a
  hit. Every action it built must have a named reason:

| Variant | Built | Explained by |
|---|---|---|
| `--release` (against debug) | 3 | `release: was false, now true` |
| `--contracts=safety` | 2 | `contracts: was 2, now 1` |
| the test program (against debug) | 3 | `test: was false, now true` |
| `CC="cc -mcpu=native"` (`-march` on x86-64) | 2 | `cc_command: added, cc -mcpu=native` |
| a standard library with one comment added | 1 | `toolchain: changed` |
| `CPATH` | 2 | `env CPATH: added, /opt/no-such-include` |
| `SDKROOT` (macOS) | 2 | `env SDKROOT: added` |
| `MACOSX_DEPLOYMENT_TARGET=12.0` (macOS) | 2 | `env MACOSX_DEPLOYMENT_TARGET: added, 12.0`, and the program says `minos 12.0` |

- **One production per action:** across every build, 23 actions were built
  and no key was built twice.
- **Not supported yet:** another target, which `build --target` refuses as
  an unknown option, since the compiler builds for the host only; and
  generated headers, since the compiler cannot import a C header.
  Generated Andlang packages are covered by `tests/cli` section 12.

Writing this test found that the C tools inherited the environment
without recording it, so `MACOSX_DEPLOYMENT_TARGET` returned a wrong
program. It is fixed in [The C tools' environment](build-v0.md). The
explanations for CPU and another compiler come from the `CC` command,
which compile and link keys now record whenever it is not plain `cc`.

## Incremental against clean (`tests/incremental`)

Acceptance test 2 of #20, run in CI (`scripts/incremental.sh`), on
Windows too. The wrappers that log every process the build starts, and
make the edit during emit-c, are C programs the suite builds with `CC`,
so it needs no shell. A program
and its library are edited step by step and built through one store,
with every function its own C unit (`ANDLANG_SPLIT_FUNCTIONS=0`). After
each edit the same tree is copied and built from nothing in an empty
store. The two must agree on exit status, the program's output, the
compiler's diagnostics, and the bytes of every output: the C and its
header, each object the link reads, and the program. Each step also
bounds how many units were compiled and whether the program was linked.

The header's bytes stand in for the interface today, since the compiler
emits no other. When it emits D022's interface projections, those are to
be compared too.

Three further checks don't rest on the build's own record or on the
clean build agreeing:

- **Processes.** The compiler and the C compiler are run through
  wrappers that log every process they start. In each step the emit-c
  runs, C compiles and links in that log must equal what the build
  record says it built. A build that ran more than it reports fails.
- **A sentinel.** The test knows what the program must print after each
  edit that changes behavior, and checks it. A clean build made by the
  same broken tool could agree with a wrong incremental one; the
  sentinel would not.
- **Edits the file system can hide.** One edit is given a fixed
  modification time. The next has the same size and the same time, and
  must still be built. Another edit is made by the compiler wrapper while
  emit-c runs. That build must fail and name the file, and the next one
  must match a clean build of what the file then holds.

| Edit | Incremental build |
|---|---|
| cold | emit-c built, 4 of 4 units compiled, link built |
| one function's body in the library | emit-c built, 1 of 4, link built |
| that edit reverted | emit-c hit, 0 of 4, link hit |
| a comment at the end of the library | emit-c built, 0 of 4, link hit |
| a comment at the top of the library | emit-c built, 1 of 4, link built |
| a call to a function not defined yet | fails, status 1, `error[E0305]: unknown name` |
| the function added | emit-c built, 4 of 4, link built |
| an import the library does not have yet | fails, status 1, `error[E0305]: no item named` |
| the name added to the library | emit-c built, 4 of 4, link built |
| the name removed again | fails, status 1; no stored result answers |
| back to the first program | emit-c hit, 0 of 4, link hit |
| a signature change | emit-c built, 4 of 4, link built |
| an edit with a fixed modification time | emit-c built, 1 of 4, link built |
| another edit, same size and same time | emit-c built, 1 of 4, link built |
| an edit made while emit-c runs | fails, status 2, naming the file |
| the next build | emit-c built, 1 of 4, link built |

- **Comment at the top:** the lines below it move, and the C records
  source lines for panics, so the library's unit is compiled again.
- **Adding or removing a function** compiles every unit again, because
  every unit includes one header with every prototype. That is the
  compiler's unit design (`emit_split.and`), and narrowing it is #3/#4
  work.
- **Not measured:** checks and specializations happen inside the
  compiler's one emit-c action, so they need the compiler's own counts.
- **An import the library lacks** gets the compiler's `E0305`,
  incrementally and from nothing alike.

Negative controls, each restored afterwards:

- With the packages left out of the emit-c key, 23 checks failed when the
  suite had its first 12 steps: the incremental build reuses C that the
  clean build does not produce, and passes where the clean build fails.
- With a compile key that never repeats, 7 checks fail: every step that
  should compile at most one unit compiles all 4.
- With each source's digest taken from its size and modification time
  instead of its contents, 5 checks fail. The same-size, same-time edit
  is taken from the store: its output differs from the clean build's, and
  the sentinel shows the old answer.

## Faults (`tests/faults`)

Acceptance test 4 of #20, the parts one machine can cause on demand, run
in CI (`scripts/faults.sh`). After each fault the next build must succeed
and match a clean build, no partial result may be used, and collection
must reclaim what the fault left.

- **Kills at 12 points** spread over a cold build's whole run, each with a
  new private value: the next build succeeded, printed the new answer and
  made the same bytes as a clean build, and the build after was all hits,
  12 of 12. Every blob then verified, and `cache gc` removed the staging
  entries the kills left (6 in one run).
- **The linker killed** after writing half a program: the build failed, and
  the next one linked again and ran.
- **A stored object truncated, or removed**, together with the program, so
  the link reads it again: the build said the result was unusable, rebuilt
  it to the same bytes, and the next build was all hits. **A byte flipped
  in place** is found by `cache verify`, which removes it, and the next
  build restores it.
- **The store moved** with `mv`: builds against the new place are all
  hits and it verifies; a build naming the old place starts a new store.
- **A source edited while the C is compiled**: that build is of the
  sources it hashed, the next of the edited ones, matching a clean build.
  An edit the compiler might read fails the build (tests/first-result).

The truncation found a bug. A rebuilt blob whose digest was already in the
store, at the wrong size, was taken as stored, because the bytes of one
digest are the same. So the damaged file stayed, every later lookup found
it damaged again, and a link that read it failed. Storing a blob now
replaces, by rename, one that is there with another size. A store unit
test covers it, and with the old store this suite fails at the
truncation. The Cargo shim reads a stored archive before it uses it, so it
also finds one with wrong bytes at the right size. It builds the archive
again, and `replace_file` puts the new copy in place by rename.

The suite runs on Windows too, in the Windows workflow with MinGW-w64.
Its C compiler wrapper, which edits a source during a compile and kills
the linker, is a C program it builds with `CC`, so it needs no shell. A
kill there is `TerminateProcess` on andlang-build alone: the compiler and
C compiler it started run on, as they would after a crash, while the
next build starts.

Not covered here: a full disk (tests/diskfull), kills among 20 concurrent
worktrees (tests/worktrees) and a crash of the whole machine.

## 20 worktrees (`tests/worktrees`, `tests/diskfull`)

Acceptance test 3 of #20. `tests/worktrees` starts 20 Git worktrees of one
repository at a barrier, against one store, sampling the bytes of the
store and the views every 20 ms while they run (the peak). It covers
identical, divergent and overlapping changes, a store per worktree for
comparison, builds while `cache gc` evicts in a loop, a kill, a
corruption and a job limit. Two rounds were added:

- **Independent progress:** in the divergent round, each build's tools are
  placed on one clock from its trace. At most 16 tools ran at once, and
  all 20 builds ran a tool while another build's was running.
- **Overlapping dependency versions:** worktree i uses version `0.(i % 3 +
  1).0` of the json package. emit-c ran 3 times and the other 17 builds
  waited for those; 3 new blobs were stored, for 3 versions and 20
  worktrees. The three versions make the same C here, so one compile and
  one link served all of them.

`tests/diskfull` adds a round of 8 divergent builds at once on its 32 MiB
volume, filled to 2 MiB free with a 1 MiB reserve, while `cache gc` runs
in a loop: in one run all 8 succeeded with 33 collections meanwhile. Any
failure must be a full disk, every blob must verify, and with room again
every build succeeds.

