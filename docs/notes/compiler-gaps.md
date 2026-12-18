# Self-hosted compiler gaps hit while writing andlang-build

[Compiler #27](https://github.com/acoliver/andlang/issues/27) started with
`83de6800`. We checked the examples below with `scripts/andlang` on macOS
arm64 at the build tool's pin at the time, `827bcbf6`. None blocks the
toolchain. The pin moved to `7d82d188` on 2026-12-18, and the examples
have not been rechecked there.

## What to use on this pin

| Construct | Result | What works |
|---|---|---|
| `sha256.digest(data)` without an import | `not yet ported: calls of paths: sha256.digest` (exit 3) | `import sha256.{digest}`, then `digest(data)` |
| `std.path.join(a, b)` without an import | E0200, unsupported standard library function | `import std.path`, then `path.join(a, b)` |
| `.Object(mut ref members)` | E0200, unsupported `ref` binding | Use `std.mem.replace` to take the value out, match with `var` and put the value back. |
| `text.parse[i64]()` or `i64.parse(text)` | E0200 for the method call, E0403 for the associated function | We parse integers directly and use `strtod` for floats. |
| `assert_eq(a, b)` for `Option[i32]` or `Option[String]` | E0405 says `==` is undefined, but the comparison itself works. | `assert(a == b)` passed for both types, including `None`. |
| `slice.contains(s)` on `[String]` | E0405 for a `String` argument, E0401 for `str` | Call `contains` on the `List[String]` if available. Both argument types passed hit and miss tests. For a slice, loop and compare `as_str()` values. |

## Syntax and diagnostics

`?.` is one token. The core profile excludes optional chaining, so
`v.checked_mul(10)?.checked_sub(d)?` gets E0200. To propagate failure
from each call, write `(v.checked_mul(10)?).checked_sub(d)?` or split the
calls as in [the JSON parser](../../pkgs/json/src/lib.and). The parenthesized
form gave 98 for `v = 10, d = 2` and returned `None` on overflow in either
operation.

`match mut self` gets E0200 about closures. The message is misleading.
The specified way to request exclusive access is the `mut ref` binding
above. A separate `@should_panic` after `@test` also gets E0200. The
supported form, `@test(should_panic)`, passed with a panicking test.

The spec puts `NAN` in `std.math`. That module is absent on this pin.
Both `import std.math` and the nonstandard `f64.NAN` exit 3.

Calling `s.as_str()` when `s` is already a `str` now gives E0403 with
file, line and column in `check`, `build` and `run` (exit 1). The earlier
report on `fe431781` gave only a function number. Pass `s` directly.

## Reports that need a separate reproducer

The original pointer error did not recur. With `p: *mut *mut *u8`, both
`**p` and `*(*p).add(i)` passed `check` in an `unsafe` block. So did
`const p = *_NSGetEnviron()` followed by `*p.add(0)` with that return
type on the external function. These are compile checks only. The
[process code](../../pkgs/sys/src/proc.and) still uses `*usize`.

The [second-user Windows run](https://github.com/acoliver/andlang-build/actions/runs/49513581881)
reported `File exists` when the build store directory was inaccessible.
`create_dir_all` kept the creation error when the subsequent attribute
lookup failed. The build exited 2. We did not repeat that run on macOS.

When checking exit status, capture the command's output before using
`head`. By default the shell reports the last command's status in a pipeline.
