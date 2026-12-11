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
names its process in a refusal (`build.launch`). The build looks for
`ASP: Security policy would not allow process: PID,` with `log show
--last 5m`, twice, a second apart, since the line can arrive just after
the process is reaped. It then prints:

```
note: macOS refused to start PROGRAM (the system log has "Security policy would not allow process: PID"); running it again
```

A program killed for any other reason has no such line, so it is not run
again, and its status is passed on (`run` exits 128 + 9). A retry on every
SIGKILL would also hide a program killed for a real reason, such as
running out of memory. On Linux nothing is looked up.

- **Tested:** the matching is unit-tested on the line the kernel logged for
  the `tests/cli` failure of 2026-12-11, and on pids that share a prefix.
  `tests/cli` runs a program that kills itself before printing. It runs
  once and `run` exits 137. With the log condition removed by hand, it ran
  twice, with a false note.
- **Not tested end to end:** the retry after a real refusal, since the
  kernel's refusal cannot be caused on demand. After a load of 26 to 47 it
  was seen 2 times in 150 builds. At a load of 12 to 22, `hardlink-exec`
  saw no kill in 20000 runs. It now prints the CPU time and peak memory of
  each killed run; normal runs of a small C program used at least 1.3 ms
  and 1.4 MB. The retry does not depend on those numbers.
- **Cost:** reporting a real SIGKILL on macOS takes about 3.5 s longer,
  for the log queries; a run that does not end that way is unaffected.
