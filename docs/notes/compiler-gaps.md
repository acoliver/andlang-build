# Self-hosted compiler gaps hit while writing andlang-build

Pinned compiler: acoliver/andlang 83de6800. Each entry has the message,
the construct, and the workaround used here. None blocks the toolchain.

| Message | Construct | Workaround |
|---|---|---|
| `not yet ported: calls of paths` | `sha256.digest(x)` (package-qualified call) | import the name |
| `this standard library function is not yet supported by stage0` | `std.path.join(a, b)` | `import std.path`, then `path.join` |
| `not yet ported: '*' of a value that is not a raw pointer` | dereferencing `*mut *mut *u8` (pointer to pointer) | treat the array as `*usize` and cast entries to `*u8` |
| `not yet ported: paths as values` | `f64.NAN` | avoid the constant |
| `` `ref` bindings are not yet supported by stage0 `` | `match self { .Object(mut ref members) => members.push(v) }` | `std.mem.replace` the value out, match with `var`, put it back |
| `closures are not yet supported by stage0` | reported for `match mut self { ... }` (not a closure) | as above; the message is misleading |
| `optional chaining is not yet supported by stage0` | `v.checked_mul(10)?.checked_sub(d)?` | split into two statements |
| `calling this kind of expression is not yet supported by stage0` | `text.parse[i64]()` | hand-written integer parse; `strtod` for floats |
| `` the attribute `@should_panic` is not yet supported `` | `@test` then `@should_panic` | `@test(should_panic)` (the spec form; the message could suggest it) |
| E0405 `==` not defined for `Option[String]`, `Option[i32]` | `assert_eq(opt, Some(3))` | `assert(opt is Some(3))`, or compare a rendered string |
| E0405 via `contains`: `==` not defined for `String` | `list_of_strings.contains(s)` | loop comparing `as_str()` |

Also observed: `andlang test` exits 0 when piped through `head` only
because of the pipe; it exits 1 on compile errors and failed tests, as it
should.
