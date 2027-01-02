# macOS sometimes kills a freshly built program on its first run

Found 2026-12-09 on the development Mac (macOS 26.4, arm64) while it was
heavily loaded by other jobs. Not seen in CI. The cause inside macOS is not
known.

## What it looks like

A build succeeds, and the first run of the new executable ends with
SIGKILL before it prints anything. One failure of a library-test check in
`tests/cli` was captured with this cause:

```
link       built   0.032s  eacb5e8aa3df  program 40680 bytes
view       linked  .../legacy/target/andl/debug-test/legacy
andlang-build: cannot list the tests: `.../debug-test/legacy` ended with signal: 9 (SIGKILL)
```

Running the same command again passes.

Two earlier failures of library-test checks were not captured, because the
error then did not say how the program ended. They may have been this.

## What was measured

- **Through andlang-build:** 150 fresh builds of the `legacy` fixture's
  test program, each into an empty store, each followed by `test`. Two of
  the 150 first runs were killed.
- **The file is not damaged.** Each killed program then ran 200 times out
  of 200. `codesign -v` accepts it, its SHA-256 is the store blob's name,
  and it is byte-identical to the programs that were not killed.
- **The kernel refused it.** For each kill the system log has
  `ASP: Security policy would not allow process: PID, PATH` from
  `AppleSystemPolicy`, beside errors from `syspolicyd`
  (`Unable to initialize qtn_proc: 3`).
- **It is not only this tool's programs.** In the same three hours the
  kernel logged the same refusal 114 times for an npm script and 36 times
  for two unrelated local tools.
- **Without any Andlang code:** `tests/macos-exec/hardlink-exec.c` copies an
  executable to a new file, gives it names as the store and the view do,
  and runs it. Two of 6000 such runs were killed, with the same log line.

In the log the kernel names the file by a path that never existed: the
view's directory with the store blob's file name. The file has both names
as hard links.

## A program can also be held before it starts

On 2026-12-22, on the same Mac under load, section 22 of `tests/cargo`
failed: two managed programs were launched, printed nothing and were
killed by the test 60 s after it began to wait for each. The system log
shows them waiting for macOS:

- The kernel checked the signature of both at 13:08:39.8 and 13:08:40.0.
- `syspolicyd` logged its scan result for the program at 13:09:23.7, 44 s
  later. The kernel then checked the provider library the program loads.
- At 13:09:25.8 and 13:10:29.3 the log has `ASP: Sleep interrupted` with
  `signal 0x100`, the bit for SIGKILL, for the two processes. That is the
  test's own kill, which reached them inside the policy check.

There is no refusal line for either process, so this is a delay and not
the kill described above. The same section passed 10 times out of 10
afterwards. The suite's waits now give up after 10 minutes. `andlang
cargo run` has no limit of its own and waits for the program.

On 2026-12-24, at a load of about 10 to 15, `scripts/test-install.sh`
stopped for more than 17 minutes in section 4. It was waiting for a
two-line shell script that stands in for `mv`, which had started at
13:19:11 and used no measurable CPU time. It was still there at 13:36:50
and gone by 13:38:04. The test then went on, and passed with 94 checks.
No line from the kernel or `syspolicyd` between 13:19:10 and 13:21:30
names the process or its directory, so the cause is not known. It may not
be the delay described above.

## Seen again in tests/cargo

On 2026-12-23, at a load of about 22 to 27, section 3 of `tests/cargo`
failed: the first run of a rebuilt program printed nothing. For process
95546 the log has the refusal line above, and `syspolicyd` logged
`Terminating process due to Gatekeeper rejection` in the same millisecond.
The stored program ran correctly afterwards. The suite's `run` helper now
starts programs through `build.launch`, so such a run is tried once more.
The suite's other launches do not go through it.

## Seen again in tests/compare

On 2026-12-23 at 18:44:27, at a load of about 16 to 21, `run` in
`tests/compare` exited 137 instead of 3. The log has the refusal line for
process 6694, and the driver's own query finds it. The driver still did not
run the program again. The line named the view's directory with the store
blob's file name, as described above. The check then accepted only a path
that leads to the program's file, and no file has that path. It now
accepts this form too.

## A different kill: a signed program rewritten in place

On 2026-12-24 section 78 of `tests/cargo` failed three checks. The test
replaced the driver by writing the new bytes into the same file, and the
next run of it ended with SIGKILL. The crash reports say `Code Signature
Invalid`, and the file itself was intact. The build script that ran the
driver exits 1 when its child is killed by a signal, so Cargo showed only a
failed build script.

Rewriting a driver in place that had already run gave a SIGKILL on a later
run in 10 of 15 tries. Replacing it by rename gave none in 15. The test now
renames. `andlang install` and the placement of a managed program already
write a new file and rename it.

## What is not known

- Why macOS refuses these runs. The load on the machine was between 26 and
  47 during the measurements, and several hundred compiler processes from
  other work were running.
- Why the rate through andlang-build (2 of 150) is higher than in the C
  program (2 of 6000).
- Whether hard links matter. The C program's variant with no pin link had
  0 kills in 3000 runs, and the two variants with one had 1 in 3000 each.
  That is too few to tell them apart. The run was cut off before the
  variants that copy or clone the file, so those have no result.
- Whether a quiet machine shows it at all.

## What the tool does

When a test program cannot list its tests, the error gives how the program
ended and what it printed. Before, it said only that the program failed,
which is why the first occurrences could not be explained.

A program this build made, run by `run` or `test` (the listing and each
test), that ends with SIGKILL is run once more only if the system log
names its process and its file in a refusal (`build.launch`). The build
looks for
`ASP: Security policy would not allow process: PID, PATH` with `log show`,
twice, a second apart, since the line can arrive just after the process is
reaped. It reads only the kernel's own lines, and only those whose
`machTimestamp` is not before the value `mach_continuous_time` gave just
before the program was started. An older refusal of another process with the
same number does not count, even in the same second. PATH must lead to the
program's file, or be the program's directory joined to its blob's name,
which is the SHA-256 of the program's bytes and `.x`. It then prints:

```
note: macOS refused to start PROGRAM (the system log has "Security policy would not allow process: PID"); running it again
```

A program killed for any other reason has no such line, so it is not run
again, and its status is passed on (`run` exits 128 + 9). A retry on every
SIGKILL would also hide a program killed for a real reason, such as
running out of memory. On Linux nothing is looked up.

- **Tested:** the matching is unit-tested on a line the kernel logged on
  2027-01-01, on the same line with a start one tick later, on pids that
  share a prefix, on the same pid with another file, on a file named through
  a link, and on the view's directory with the blob's name.
  `tests/cli` runs a program that kills itself before printing. It runs
  once and `run` exits 137. With the log condition removed by hand, it ran
  twice, with a false note.
- **The two clocks, measured:** on 2027-01-01, 40 lines written with `logger`
  had a `machTimestamp` 2.4 to 3.8 ms after the clock read before each
  start. Their wall time was 34 to 35 ms before the wall clock read then, so
  the wall time cannot decide this. The query starts a second early for the
  same reason. The Mac had not slept since it started, so the clocks were
  not compared across a sleep.
- **Checked against a real refusal by hand:** on 2026-12-23 the kernel
  refused process 8260 at 13:06:42. The query for that process finds the
  line when it starts at that second, and nothing when it starts at the
  next one.
- **Not tested end to end:** the retry after a real refusal, since the
  kernel's refusal cannot be caused on demand. After a load of 26 to 47 it
  was seen 2 times in 150 builds. At a load of 12 to 22, `hardlink-exec`
  saw no kill in 20000 runs. It now prints the CPU time and peak memory of
  each killed run; normal runs of a small C program used at least 1.3 ms
  and 1.4 MB. The retry does not depend on those numbers.
- **Cost:** reporting a real SIGKILL on macOS takes about 3.5 s longer,
  for the log queries; a run that does not end that way is unaffected.
