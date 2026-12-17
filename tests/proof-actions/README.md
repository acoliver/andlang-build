# Could proof builds reuse the existing action store?

This opt-in experiment for [#80](https://github.com/acoliver/andlang-build/issues/80)
uses the same JSON, SHA-256 and store packages as the build driver.
Run from the repository root with a configured compiler and standard library.

```sh
ANDC=/absolute/path/to/andlang sh tests/proof-actions/check.sh
```

The test publishes a one-byte stand-in for a successful development compile
in a temporary store. It checks a hit on the same inputs and a miss on each
independent change to action, prover, environment, dependency or module.
No prover runs. No normal build, CLI option, cache schema or policy changes.

## Proposed boundary

* First let an explicit verification target delegate the module graph to
  Rocq's dependency tools or Lake. Pass through the job budget, cancellation,
  tool errors, timings and output locations. Keep ordinary builds independent.
* Before allowing reuse, capture a complete input manifest. Replace the test
  strings with logical module name and source digest, ordered imported artifact
  names and digests, exporter and generated Core, executable and standard
  library identities, plugin closure, flags, load paths and relevant environment.
  Treat missing dependencies and unknown reads as uncacheable. Test the same
  checkout in a different directory for embedded paths before sharing across roots.
* Use the existing producer lock and store guard, recheck after locking, run
  in a clean directory and publish only complete outputs on success. Test
  cancellation, competing jobs, corrupt blobs and missing imports on real
  artifacts. A kind tag prevents accidental reuse across modes. It cannot
  establish provenance or prove a cached object safe.
* Keep the fresh kernel replay and assumptions audit required by the compiler
  outside this cache. A warm development build never satisfies that gate.
  A solver timeout or unknown result cannot be published as a proof.

The next useful measurement is cold, warm, leaf edit and shared import edit
with [the compiler experiment](https://github.com/acoliver/andlang/pull/227).
If delegation gives comparable latency, keep scheduling in the native tool
and use the driver for orchestration and trace reporting only.
