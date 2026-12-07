Part of #18 (#19, #20, #24). Filed from the build toolchain effort, which now lives in [acoliver/andlang-build](https://github.com/acoliver/andlang-build). Checked against 83de6800.

The toolchain is written in Andlang and needs operating system access that `std` does not provide yet. I am not blocked on this. Until an item lands in `std`, the toolchain carries its own `extern "C"` binding in a local `sys` package, the way `compiler/src/packages.and` binds `realpath`. When `std` gains the item, the toolchain switches to it and deletes its copy.

I plan to send PRs for the items below myself, in small batches, from branches on this repository. If you would rather implement some of them, or want a different shape, say so here and I will follow your version. Signatures use `[]` generics and will move to `<>` with D026.

## 1. Specified in the core profile, not implemented

These are already in `docs/spec/core/stdlib.md` or the core rows of `docs/spec/full/16-stdlib.md`, so they need implementation rather than design.

| Item | Toolchain use |
|---|---|
| `fs.read(path) -> Result[List[u8], io.Error]` | hashing object files and archives, which are not UTF-8 |
| `fs.write(path, data: [u8])` | writing blobs into the store |
| `fs.read_dir(path) -> Result[List[String], io.Error]`, sorted | package discovery, store GC, worktree scans |
| `fs.metadata`, `fs.open`, `fs.create` | size and mtime checks, streaming hashes |
| `env.var`, `env.current_dir` | workspace root discovery |
| `Path`, `PathBuf` | path handling beyond string joins |
| `io.Reader`, `io.Writer`, buffered I/O | streaming large files through SHA-256 |
| `std.hash` default hasher and `FxHasher` | maps keyed by digests |

## 2. Where the spec and `stage0/std` disagree

I would like to know which side is intended before more code depends on either.

| Spec (`core/stdlib.md`) | `stage0/std` |
|---|---|
| `fs.write(path, data: [u8])` and `fs.write_string(path, s)` | `fs.write_file(path, contents: str)` only |
| `fs.exists(path) -> bool` | `fs.exists(path) -> Result[bool, Error]` |
| `Command.run(self) -> Result[Output, io.Error]` | `Command.output`, `status`, `spawn`, `Child.wait` |

## 3. Not in the spec

The smallest set the shared store, the scheduler and the measurement harness need. I propose these for `std` because other programs will want them too. If you think any belong only in the toolchain, I will keep them there.

**Filesystem**

| Proposed | Why | Platform notes |
|---|---|---|
| `fs.create_new(path, data: [u8])`, `EEXIST` if present | lease files, race-free publication | `O_CREAT\|O_EXCL`; Windows `CREATE_NEW` |
| `fs.hard_link(from, to)` | read-only worktree views of store blobs | fails across volumes; caller falls back |
| `fs.clone_file(from, to)` | copy-on-write user outputs | `clonefile` (APFS), `FICLONE` (Linux), `FSCTL_DUPLICATE_EXTENTS_TO_FILE` (ReFS); an unsupported error elsewhere |
| `fs.symlink(target, link)`, `fs.read_link` | run views, tool discovery | Windows needs privilege or developer mode |
| `fs.set_readonly(path, bool)` | protect shared inodes | |
| `File.sync_all()` | durable publication before rename | `fsync`; `FlushFileBuffers` |
| `File.lock_exclusive()`, `try_lock_exclusive()`, `unlock()` | index updates and GC without a daemon | `flock`; `LockFileEx` |
| `Metadata`: `len`, `modified`, `is_dir`, `is_file`, `is_symlink`; on Unix `dev`, `ino`, `blocks`, `nlink` | change detection; physical bytes with hardlinks counted once (#2, #20) | `st_blocks` is in 512-byte units |
| `fs.available_space(path) -> Result[u64, io.Error]` | free-space reserve and backpressure | `statvfs`; `GetDiskFreeSpaceExW` |

**Processes**

| Proposed | Why |
|---|---|
| `Command.current_dir(dir)` | run the compiler and Cargo in a package directory |
| `Command.env(k, v)`, `env_remove(k)`, `env_clear()` | actions with a declared environment |
| `Command.stdin_from(path)`, `stdout_to(path)`, piped stdout | protocol messages and per-action diagnostics |
| `Child.try_wait() -> Result[ExitStatus?, io.Error]` | several actions at once without blocking on one |
| `process.wait_any` or equivalent (`waitpid(-1)`) | wake when any action finishes |
| `Child.kill()`, `ExitStatus.signal() -> i32?` | cancellation; reporting a crashed compiler |
| CPU time and peak RSS of a finished child (`wait4`) | the #24 measurement protocol |

**Time**

`std.time` is listed only in the full profile. The toolchain needs `Instant` and `Duration` for action timings and traces from the start, and `SystemTime` for lease expiry and GC age. I propose moving `Instant` and `Duration` into the core profile.

**Not for `std`**

SHA-256, JSON and a TOML subset stay as ordinary packages in andlang-build. They can move later if other programs need them.
