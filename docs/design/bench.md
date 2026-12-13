# Benchmarks

Status: built, for acoliver/andlang#19 ("benchmark selection"). Checked by
`tests/cli` section 23.

The language has no benchmark attribute, so a benchmark is a program, as
in Cargo with `harness = false`:

```
mylib/benches/parse.and          # or benches/parse/main.and and its modules
```

These are laid out and built as examples and integration tests are
(`targets.md`): a package andlang-build writes under
`target/andl/benches/NAME/`, depending on the library and its path
dependencies, built through the store. A benchmark is always built in
release mode, with the release contract mode, since that is what it
measures.

## `andlang bench`

```
andlang bench [-p NAME | --workspace] [--bench NAME] [--runs N] [-- ARGS]
```

For each benchmark of the selected members, in name order:

1. Build it in release mode.
2. Run it once to warm the caches, and print what it printed, so a
   benchmark can report measurements of its own.
3. Run it `N` more times (default 10), timing each run from start to
   exit.
4. Print one line, with the load average before the first timed run and
   after the last:

```
parse  10 runs  min 12.41ms  median 12.90ms  max 14.02ms  load 3.12 -> 3.40
```

- **Failures.** A run that exits with a status other than 0 stops the
  benchmark, prints what that run printed, and fails the command. A
  panic's location names the benchmark's file, as in `test`.
- **Output.** Standard output and standard error are kept apart, then
  printed in that order, so neither overwrites the other.
- **Arguments.** Those after `--` are passed to every run.
- **Mistakes.** A `--bench` name that matches nothing is an error. `--runs`
  must be at least 1.

## Why the load average

A run's time depends on what else the machine is doing, and developer
machines and CI runners are rarely idle. The line reports the load
around the timed runs, so a slow result on a busy machine can be told
from a slow program. Nothing is adjusted for it.

## What the tests show

`tests/cli` section 23 (+3):

- a benchmark is built in release mode only, gets its arguments, prints
  its output once, then its times and the load;
- `--bench` selects one, and a repeat takes its build from the store;
- a failing benchmark stops `bench`, and its output and panic location
  name `benches/fails.and`;
- a missing name and a bad `--runs` are errors.

Two negative controls fail their checks:

- with the release build left out, the first check fails;
- with both streams written to one file, the failing-benchmark check
  fails, and so does a doc test check. The doc-test runner had the same
  bug: a block that printed and then panicked lost what it printed. It is
  fixed here, and section 22 now checks it.

## Limits

- **Whole-program time.** Each run includes starting the process. A
  benchmark that wants to time one function times it itself and prints
  the result.
- **No comparison with a saved baseline.** Results are printed, not
  stored.
- **No statistics beyond min, median and max.** There are no confidence
  intervals or outlier tests, as `criterion` has.
