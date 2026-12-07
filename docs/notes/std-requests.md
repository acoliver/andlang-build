# Standard library requests from the build toolchain (draft)

Draft for review before filing on acoliver/andlang. The standard library
ships with the compiler (`stage0/std`, runtime in `stage0/runtime`), so
these go to the compiler agent as issues or PRs. Checked against
acoliver/andlang at 1e29aaf. Signatures use the current `[]` generic
syntax and will follow D026 (`<>`) when std migrates.

Until each item lands, the toolchain carries an equivalent in a local `sys`
package of `extern "C"` libc bindings, as `compiler/src/packages.and`
already does for `realpath`. When std gains the item, the toolchain switches
and deletes its copy.

## 1. Specified in core, not implemented

These are in `docs/spec/core/stdlib.md` or the core rows of
`docs/spec/full/16-stdlib.md`. They need implementation, not design.

| Item | Spec | Toolchain use |
|---|---|---|
| `fs.read(path) -> Result[List[u8], io.Error]` | core stdlib.md | hashing object files and archives, which are not UTF-8 |
| `fs.write(path, data: [u8])` | core stdlib.md | writing blobs into the store |
| `fs.read_dir(path) -> Result[List[String], io.Error]`, sorted names | core stdlib.md | package discovery, store GC, worktree scans |
| `fs.metadata`, `fs.open`, `fs.create` | full 16.2, core profile | size and mtime fast checks, streaming hashes |
| `env.var`, `env.current_dir` | full 16.2, core profile | workspace root discovery |
| `Path`, `PathBuf` | full 16.2, core profile | path handling beyond string joins |
| `io.Reader`, `io.Writer`, buffered I/O | full 16.2, core profile | streaming large files through SHA-256 |
| `std.hash` default and `FxHasher` | full 16.2, core profile | in-memory maps keyed by digests |

## 2. Spec and implementation disagree

Worth settling before more code depends on either form.

| Spec (core stdlib.md) | Implementation (`stage0/std`) |
|---|---|
| `fs.write(path, data: [u8])` and `fs.write_string(path, s)` | `fs.write_file(path, contents: str)` only |
| `fs.exists(path) -> bool` | `fs.exists(path) -> Result[bool, Error]` |
| `Command.run(self) -> Result[Output, io.Error]` | `Command.output`, `status`, `spawn`, `Child.wait` |
| not listed | `fs.copy_file`, `fs.rename`, `fs.remove_dir` (full 16.2 lists `copy_file` and `rename`) |

## 3. Not in the spec: proposed additions

Smallest set the store, scheduler and measurement harness need (#20, #24).
Each item says whether it belongs in std or only in the toolchain.

### 3.1 Filesystem (std)

| Proposed | Why | Platform notes |
|---|---|---|
| `fs.create_new(path, data: [u8])`, fails with `EEXIST` if present | lease files and race-free publication | `O_CREAT\|O_EXCL`; Windows `CREATE_NEW` |
| `fs.hard_link(from, to)` | read-only worktree views from store blobs | fails across volumes; caller falls back |
| `fs.clone_file(from, to)` | copy-on-write user outputs | `clonefile` on APFS, `FICLONE` on Linux, `FSCTL_DUPLICATE_EXTENTS` on ReFS; returns an unsupported error otherwise |
| `fs.symlink(target, link)`, `fs.read_link` | run views and tool discovery | Windows needs privilege or developer mode |
| `fs.set_readonly(path, bool)` | protect shared inodes from mutation | |
| `File.sync_all()` | durable publication before rename | `fsync`; `FlushFileBuffers` |
| `File.lock_exclusive()`, `try_lock_exclusive()`, `unlock()` | index updates and GC without a daemon | `flock`; `LockFileEx` |
| `Metadata` fields: `len`, `modified`, `is_dir`, `is_file`, `is_symlink`, plus Unix `dev`, `ino`, `blocks`, `nlink` | change detection, physical byte accounting with hardlinks counted once | `st_blocks` is 512-byte units |
| `fs.available_space(path) -> Result[u64, io.Error]` | free-space reserve and backpressure | `statvfs`; `GetDiskFreeSpaceExW` |

### 3.2 Processes (std)

| Proposed | Why |
|---|---|
| `Command.current_dir(dir)` | run the compiler and Cargo in the package directory |
| `Command.env(k, v)`, `env_remove(k)`, `env_clear()` | hermetic actions with declared environment |
| `Command.stdin_from(path)`, `stdout_to(path)`, piped stdout | protocol messages and captured diagnostics per action |
| `Child.try_wait() -> Result[ExitStatus?, io.Error]` | run N actions concurrently without blocking on one |
| `process.wait_any(children: [Child])` or equivalent | wake when any action finishes (`waitpid(-1)`) |
| `Child.kill()`, `ExitStatus.signal() -> i32?` | cancellation and reporting crashed compilers |

### 3.3 Time and resources

| Proposed | Where | Why |
|---|---|---|
| `time.Instant`, `time.Duration` in the core profile | std (currently full-profile only) | action timings and traces from the first release |
| `time.SystemTime` | std | lease expiry, GC age |
| peak RSS and CPU time of finished children | std `process` (`wait4` / `getrusage(RUSAGE_CHILDREN)`) | #24 measurement protocol |
| user cache directory lookup | std `env` or toolchain | store default: `~/Library/Caches`, `$XDG_CACHE_HOME` or `~/.cache`, `%LOCALAPPDATA%` |

### 3.4 Toolchain packages, not std

SHA-256, JSON and a TOML subset parser. These live in the toolchain repo
as ordinary packages with test vectors. They can move to std later if other
programs need them.

## 4. Installed layout

`compiler/src/loader.and` and `emit_unit.and` default to `stage0/std` and
`stage0/runtime` relative to the current directory. Outside the andlang
repo root the compiler fails unless `ANDLANG_STD_DIR` and
`ANDLANG_RUNTIME_DIR` are set. An installed toolchain needs the compiler to
find std and the runtime relative to its own executable (for example
`<prefix>/bin/andlang` with `<prefix>/lib/andlang/std` and
`<prefix>/lib/andlang/runtime`), keeping the environment variables as
overrides. This needs the executable's own path (`/proc/self/exe`,
`_NSGetExecutablePath`, `GetModuleFileNameW`), which is one more small std
item: `env.current_exe()`.
