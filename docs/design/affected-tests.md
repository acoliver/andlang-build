# Which tests need to run?

Proposal for [#72](https://github.com/acoliver/andlang-build/issues/72).
The current [runner](../../pkgs/build/src/tests.and) discovers tests and
starts a process for each selected name. Keep that as the default and
the reference implementation. These flags and records are proposed.
[Blood](https://blood-lang.org/) motivates trying this on individual tests.

## A changed answer with the same executable

Use the [managed provider workload](../results/2026-12-14-real-disunity.md).
After a private policy edit the same Rust executable observes a new answer.
A clean compile dependency does not authorize skipping execution. Conversely,
a test registry can change while an isolated test still has identical inputs.

| Consumer | Private fee calculation changes, same signature and contract |
|---|---|
| Compiler | Recheck the changed body. Reuse unchanged caller checks and objects where D022 allows |
| Verifier | Re-establish the provider's guarantee before accepting composition. Reuse independent caller reasoning |
| Test runner | Run the fee test and the withdrawal test that calls it. Reuse an independent formatting test only with a valid result and complete inputs |

## v0.3 — compiler and driver agreement

Extend [D022](https://github.com/acoliver/andlang/blob/main/docs/design/build-architecture.md)
before the interface format freezes. The compiler owns stable test IDs
(package, target, module, declaration and case), test metadata, possible
calls and effect summaries. Keep private edges in a versioned side record
beside the build output. An unrelated private edit must leave public
interface hashes alone. The driver resolves providers and inputs, owns the
[bounded store](store.md) and records the decision in the run trace.

1. Discover the current inventory, apply target and name filters and check
   the existing no-match rules before reuse. Track additions, removals and
   changes to expected panics. Never restore an old inventory after failure.
2. From each root follow every possible execution edge, including initializers,
   constants, inlined bodies, selected generic instances, trait resolution,
   callbacks, drops, generated checks, runtime helpers and shutdown. Include
   candidate-set changes. Collapse recursion into groups and hash sorted
   members with outgoing group digests once. An observed trace can add
   dependencies but cannot exclude unvisited branches.
3. Bind the graph to the actual link and load manifest, including transitive
   Rust and native providers. Verify the selected bytes at launch. Use
   whole-artifact digests until finer correspondence is checked. For missing
   edges, unsupported foreign effects or uncertain isolation, run fresh.
4. Key a verdict by a versioned digest of the test ID, expectation,
   execution closure, relevant generated code, target, toolchain, profile,
   contract and panic modes, runner version, arguments and input snapshot.
   Include logical paths where observable. Resolve the snapshot again before
   publishing. Discard raced results. When execution cannot be bound to an
   immutable snapshot, bypass reuse, even on a matching prior digest.

## v0.4 — opt-in selection

- `andlang test --affected` runs new, changed, previously failed and
  uncertain tests. A skip requires an exact reusable success. Initially
  compute decisions in shadow mode and execute everything.
- `andlang test --fresh` bypasses verdict reads while allowing normal build
  reuse. Reject its combination with `--affected`. Keep `--no-run` free of
  verdict reads and writes.
- `--explain` prints the decision and first changed path, for example
  `withdraw -> fee -> provider changed`. Report executed, reused, failed
  and filtered counts separately. Do not print environment values.

| Input | Policy |
|---|---|
| Isolated computation | Reuse only with a complete deterministic closure. Purity alone cannot establish this |
| Bound clock, memory filesystem | Include implementation and initial state. Reset each instance between tests |
| Declared files and environment | Snapshot bytes, relevant metadata, names, missing paths, directory membership and unset versus empty variables. Untracked reads force execution |
| Live host clock, network, random input, shared writable state, scheduling stress, unknown effects | Always execute unless replaced by a checked deterministic model |

## v0.5 — reuse and acceptance

Cache only completed passes under the normal runner's exact success rules,
including expected panic handling. Publish atomically after validation.
On failure, timeout, cancellation, corruption or eviction, require a fresh run
for that key before any further reuse. An older concurrent success must not
overwrite a newer failure. Use the store's leases and byte budgets. Keep
local results separate from untrusted imported records. A test pass cannot
satisfy a proof obligation or a required fresh CI run.

Extend [graph fixtures](graphs.md) and the clean-build comparison in
[acoliver/andlang#24](https://github.com/acoliver/andlang/issues/24).
For each mutation compare selected IDs, statuses, expected output and
actual process starts to an independent empty-store run. Include a
deliberately wrong implementation behind an unchanged ABI that fails its
transitive test, then repair and revert. Also change only a fixture, a
previously absent file, a callback target, a drop, an environment value and
a contract setting. Exercise filters, test deletion, interrupted publication,
corrupt records and a concurrent provider replacement. A forced executable-only
key must fail the provider control.

Report cold and warm p50/p95 for discovery, lookup, execution and full CLI
time, plus bytes, duplicate work and evictions over 20 worktrees. Try
under 1 ms per warm in-process lookup and 100 ms for a small affected test
as measurement targets. Keep reuse opt-in until clean comparisons agree.
