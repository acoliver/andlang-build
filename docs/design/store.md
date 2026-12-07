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

An action key is the SHA-256 of a canonical JSON description of the action:
kind, tool identities, target, flags and the digests of its declared
inputs. The driver computes it; the store treats it as opaque.

A result is a JSON manifest:

```json
{"schema":1,"outputs":[{"name":"main.o","digest":"…","size":1234}],"stdout":"<digest>","created_ns":…}
```

It is written to `actions/<aa>/<key>` with `write_atomic` only after every
blob it names exists. A reader that finds a manifest therefore finds all of
its blobs, unless eviction or the OS removed them since; the reader checks,
and treats a missing blob as a miss (the cache directory can be purged by the
OS on macOS).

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

## Still to design

- Eviction: access recording (index mtime on hit), byte and entry caps,
  free-space reserve, pins for live builds and runs.
- Worktree views: hard links for read-only managed outputs, clones for user
  outputs, copies across volumes.
- CPU and memory fairness across concurrent builds (jobserver).
