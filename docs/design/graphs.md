# Dependency-graph fixtures

Status: built, for the "Dependency graph fixtures" layer of
acoliver/andlang#24. Run by `scripts/graphs.sh` (`tests/graphs`) in both
CI jobs.

Each fixture builds a program through one store, runs it, and reads the
C the build compiled back out of the store. A function's definitions are
counted there, so "no redundant copies" is checked in what was compiled,
not inferred from the output.

| Fixture | What is checked |
|---|---|
| Diamond: `app` uses `left` and `right`, which both use `base` | it runs; `base`'s functions are defined once though two paths reach them; an edit to `base` changes both results, an edit to `right` only its own; undoing both is a store hit |
| One generic, 500 callers | `largest_at[T: Ord]` called by 500 functions at `i32` and one at `i64` is defined twice, once per type; a change to it reaches every caller; undoing it is a hit |
| Two versions and an alias | `codec` 1.0.0 and 2.0.0 run side by side under two aliases, and a third alias of 2.0.0 is the same package; `show` is defined once per version; a `Token` of one version is refused where the other's is wanted |
| Two programs sharing some packages | an edit to `left`, which only `app` uses, leaves `tool`'s build a hit; an edit to `base`, which both use, rebuilds both |
| A lookup that fails, then succeeds | a missing name and then a missing module fail until each is added; the program then runs; removing the module fails it again |

The 500-caller program is large enough that the compiler splits it into
four C units, where functions are declared in `common.h` and are not
`static`. A definition is counted as a top-level line that opens a body,
in `.c` files only, so both layouts are counted the same way.

## Negative controls

| Control | Checks failed |
|---|---|
| file digests of packages without dependencies left out of the key | 3: a `base` edit gives the stale result `16 2`, and so does the generic's edit and the shared edit |
| each unit's C read twice | the 3 checks that count definitions |

## Not covered yet

- **Finer invalidation.** `emit-c` is one action per program, so an edit to
  `right` rebuilds `left`'s code too. The fixture checks results, not that
  `left` was skipped; that waits on per-package actions (#3, #4).
- **Changed features and the host/target split.** Andlang has no features
  (§9.5), and host and target are one machine until `--target` exists.
- **Generated inputs and contracts** are covered elsewhere: `tests/cli`
  section 12 and the contract variants in `tests/variants`.
