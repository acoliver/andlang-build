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

When a test program cannot list its tests, the error now gives how the
program ended and what it printed. Before, it said only that the program
failed, which is why the first occurrences could not be explained.

The tool does not retry. A retry would also hide a program that is killed
for a real reason, such as running out of memory.
