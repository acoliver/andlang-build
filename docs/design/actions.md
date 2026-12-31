# The action protocol, version 1

For acoliver/andlang#20 item 1 ("Define a versioned,
filesystem-and-manifest action protocol usable by CMake/Bazel or another
driver") and D022 section 4 of the compiler repository's
`docs/design/build-architecture.md`.

Status: `action --describe` and requests are implemented (`tests/cli`
sections 25 and 26, including two requests at once and programs with
generated packages; `tests/cargo` section 19 for Rust packages), and the
recipes below run with Ninja, Make and CMake (`tests/drivers`).

## The gap

andlang-build has these actions, each a function of declared inputs,
keyed and stored in the shared store (`pkgs/build/src/actions.and`):

| Kind | Key inputs | Outputs |
|---|---|---|
| `emit-c` | the package graph (each package's manifest and `.and` files, by digest), the compiler's identity (compiler, top-level `std/*.and`, top-level `runtime/*.h`), the profile, `ANDLANG_SPLIT_FUNCTIONS` | the C units, `common.h`, `units`, `libraries`, `cflags`, `ldflags` |
| `cc-compile` | `common.h` and one unit, by digest; every header the unit includes, by digest; the C compiler's identity and command; the args; the keyed environment; the target | one object |
| `link` | the objects in unit order, by digest; the args; the C compiler's and linker's identities; the keyed environment; the target; every library file its `-l` names can find | the program |

Only andlang-build can ask for them. Another build system can run
`andlang build` as one opaque step, or call the compiler and `cc` itself
and lose the store. Dispatcher protocol 1 forwards arguments and a
status; it has no request or response.

## What version 1 is

A coarser contract than D022 section 4 describes. A driver asks for a
program; andlang-build runs its emit-c, compiles and link with the
functions a build uses, places the program, and reports the steps with
their keys. The driver does not schedule the steps. The unit list is
known only after emit-c runs, so exposing the steps needs a driver that
can add work during a build (generated makefiles, Bazel tree artifacts),
and an archive or partial-compile kind to make them useful. Those come
later, as a list of actions in a new version.

Version 1 runs on macOS and Linux, for the host the compiler runs on.
Windows (a running program cannot be replaced, 260-character paths,
setting file times), Bazel (which reruns an action only when its declared
inputs change), and other targets come later.

## Prerequisites, each its own change

- The emit-c key without the diagnostics format (#140).
- Link keys holding the library files `-l` can find, checked again after
  the link (#142), and relative library directories refused, since the
  linker runs in a directory of the store (#145).
- Source listing that skips names beginning with `.` (#143).
- A `reason` on `Failure`, set where each failure is made, and builds
  that start again on `Changed` (#146).
- Still to do, with requests: a core of `pipeline` that runs a program's
  steps without printing, which `build` and `action` both call, so their
  keys cannot drift.

## Commands

```
andlang-build action --describe [--output FILE]
andlang-build action [--expect FILE] [--jobs N] [--diagnostics short|json]
                     [--no-depfile] REQUEST.json RESPONSE.json
```

Both are also `andlang action ...` through the dispatcher, which gains
`action` as a route to andlang-build and sets the compiler variables as
for `build`. Run directly, andlang-build needs `ANDLANG_COMPILER`,
`ANDLANG_STD_DIR` and `ANDLANG_RUNTIME_DIR`. Standard output is empty;
standard error carries only diagnostics and the message of a failure.

The request says what to build; the flags say how this driver runs it.

- `--expect FILE`: a stamp written by `--describe --output`. Its
  `toolchain` must be the current one, or the request is refused with
  reason `toolchain`, naming the components that differ. A stamp of
  another format is refused the same way, saying so.
- `--jobs N`: the most tools the request runs at once; by default the
  store's slot count, as for a build. A jobserver it can use limits it
  further; one named in `MAKEFLAGS` but not open makes it 1, as GNU make
  and a build do, with a note in the response.
- `--diagnostics`: the compiler's format for a package with errors;
  `short` by default.
- `--no-depfile`: write no depfile.

Paths are UTF-8 without NUL or newline. Arguments are resolved against
the working directory, paths in the request against the request file's
directory. Readers of a response, a stamp or a record must ignore fields
they do not know. A request refuses them, so a new request field comes
with a new protocol version; `--describe` lists the versions this
andlang-build accepts, and the request's `version` chooses.

The C compiler is the one a build uses: `CC`, split at spaces, or `cc`,
with the variables of `CC_KEYED`. A compiler whose path contains a space
cannot be named. The files its arguments name, such as a response file, are
in the stamp by their bytes. The command words are in the C keys, so a
request and a build share results only when `CC` is spelled the same way. A
C compiler whose `-dumpmachine` names another OS or architecture than the
host's, or a `CC` with `-arch` or `--target`, also inside a response file,
is refused with `unsupported`: the compiler evaluates `@cfg` for the host,
and the emit-c key has no target.

### `--describe`

Prints JSON, and exits 0, or 2 with a message when the compiler
variables are missing, the store cannot be opened, or the C compiler
cannot be run:

```json
{
  "format": 1,
  "action_versions": [1],
  "toolchain": "5d0e...",
  "components": {"andlang_build": "...", "compiler": "...", "cc_command": ["cc"], "cc": "...", "ld": "...", "library_dirs": ["..."]},
  "target": "arm64-apple-darwin25.4.0",
  "keyed_environment": {"MACOSX_DEPLOYMENT_TARGET": null, "SDKROOT": null, "LIBRARY_PATH": null, "...": null},
  "split_functions": null,
  "store": "/Users/me/Library/Caches/andlang",
  "store_from": "default"
}
```

- `toolchain` is a digest of `components`, `target`, `keyed_environment`
  and `split_functions`: what the keys depend on about the toolchain,
  plus andlang-build itself, which decides how keys are made.
  `keyed_environment` also has `PATH`, which is in no key: it decides which
  program a generator named without a path is. A request made with another
  `PATH` runs again, and its steps are hits if the tools are the same.
- `target` is `null` when the C compiler does not name one.
- `store` is the canonical store root and `store_from` one of
  `option`, `environment`, `config` or `default`. They are for diagnosis
  and not in the stamp: the store holds results and changes no output.
- With `--output FILE`, everything but `store` and `store_from` is written
  to `FILE`, by a temporary file and rename, only when it would change.
- It costs a build's toolchain detection, most of it `cc --version`:
  measured at 14.5 to 58 ms for `cc --version` alone on an M4 Max at load
  7. Remembering its output by the compiler's identity is later work.

### The request

```json
{
  "version": 1,
  "programs": [
    {"package": "../app", "name": "app", "out_dir": "bin",
     "profile": {"release": false, "test": false}}
  ]
}
```

- `programs` holds exactly one program in version 1. It is a list so a
  later version can take more; a driver wanting several programs built at
  once runs several requests.
- `package` is a directory holding an `andlang.toml` with `[package]`: a
  program, or any package when `test` is true. Its graph is loaded as a
  build loads it. `andlang.lock` is neither read nor written: for path
  dependencies it follows from the manifests, which the key covers.
  Workspace membership is not checked, since no key depends on it.
  `cargo` providers are built as `andlang build --locked --offline`
  builds them: a request never writes the program's `andlang.cargo.lock`,
  which is in the package's directory, and fetches nothing, so a crate
  not yet downloaded or a lock that needs writing fails the request until
  a build has run. The root package's `generate` providers run as in a build
  (`docs/design/generated.md`), but each package is laid out only in the
  store's scratch for the compiler, not under the package's
  `target/andl/gen`: a request writes nothing in a package's directory.
  Examples and benches cannot be named.
- `profile` has `release` and `test` (bools) and optionally `contracts`
  (`none`, `safety`, `all`); without it, what `andlang build` uses for
  that `release`, so the two share results.
- `name` matches `[A-Za-z0-9_][A-Za-z0-9_-]*`, at most 64 characters.
- `out_dir` is where the program is placed.

The request runs in this order:

1. Read the request whole (at most 1 MiB) and check it: an unknown
   version or field, a duplicate JSON key, a missing field, a value out of
   range, other than one program.
2. Load the package's graph, and refuse what is said above.
3. Open the store, detect the toolchain as a build does, refuse a foreign
   target, and compare with `--expect`.
4. Check paths. Each is taken as the canonical path of its nearest
   existing ancestor followed by the remaining names, which must not be
   `.` or `..`. Two paths overlap when one is a prefix of the other by
   components, compared without ASCII case. The request, the stamp, the
   response, `RESPONSE.json.failed`, the depfile, and the program, its
   record and its lock must not overlap one another, and none may overlap
   a package's `src` or `andlang.toml`, a package's `target/andl`, a
   generator's directory, a Cargo package's directory, the store root, or
   the std or runtime directories. With a depfile, `RESPONSE.json.always`
   (below) is one of the driver's paths too. A path the depfile must name
   that it cannot write (below) is refused.
5. Remove the old `RESPONSE.json`, `RESPONSE.json.failed`, depfile and
   `RESPONSE.json.always`.
6. Run the program's steps and place it (below). A relative library
   directory, or a library path the depfile cannot write, found when the
   link's libraries are, fails the request with `bad-request` before the
   program is placed.
7. Check what was read: load the graph again and compare its sources with
   what was hashed (`first_change`); compute each generator's key again
   from its declaration, program and inputs as they are now, and compare it
   with the key its step had; compare the compiler, std, runtime,
   andlang-build, the headers the units read, the link's library files, the
   request and the stamp with their identities. Drivers that use `restat`
   date an edge by its newest output, which is the program, placed after
   any edit made during step 6; without this check that edit would never be
   built.
8. Collect, if due, as after a build.
9. Write the depfile, then the response.

A change found at step 7, or by emit-c's or the link's own checks during
step 6, starts the request again at step 2, at most three times in all;
everything already built is a hit. A fourth fails it with reason
`changed`.

A failure in steps 1 to 4 is reason `bad-request` (or `toolchain`,
`unsupported`) and leaves the driver's files as they were, except that
`RESPONSE.json.failed` is written if its own path passed step 4. The
driver's own paths (the request, the response, the failure response, the
depfile and the stamp) are checked against one another before anything
else; if they overlap, nothing is written and the reason goes to standard
error.

### Placing a program

A placed program has a record beside it, `.NAME.andlang`, holding the
protocol version, the program's name, SHA-256 and size, and the device
and inode of the file placed. The record is how andlang-build knows the
file at `NAME` is its own; a driver may keep anything else in `out_dir`,
and must not change the program in place.

- A request takes an exclusive lock on `.NAME.andlang-lock` without
  waiting, and holds it while placing, never while holding a job slot or
  a producer lock. If another request holds it, the request fails with
  `place`: two requests placing one program at once is a driver error.
  `out_dir` and its parents are created if missing. `out_dir` is taken
  with its symbolic links resolved, so the checks above apply to where
  the program really goes; the lock and the record must not be symbolic
  links. A file system without locks
  fails the request with `place`, naming it.
- A record is external input: at most 4 KiB, parsed strictly, of a known
  version, naming exactly this `name`. A bad one is refused with `place`.
  So is a file at `NAME` with no record, or whose device and inode are not
  the ones its record names: andlang-build never replaces a file it did
  not place.
- Under the lock, every `.NAME.andlang-tmp-*` is removed: a request
  holding the lock is the only writer, so any found were left by one that
  was killed.
- If the program is there, with one link, executable, with the size and
  SHA-256 its record holds, and the new program's SHA-256 is the same,
  nothing is touched: the program keeps its time, so `restat` skips what
  depends on it. The file is hashed rather than trusted by its time,
  because CMake touches its outputs.
- Otherwise the program is written to `.NAME.andlang-tmp-PID`, created
  exclusively. The new record, naming its SHA-256 and the temporary file's
  device and inode, is written beside it and renamed over the record; then
  the program is renamed over `NAME`, which gives it a new inode, as a
  signed program on macOS needs. A request killed between the two renames
  leaves a record ahead of its program, which the next request treats as
  a program to replace. The promise is consistency after a kill, not after
  a power loss.
- A program missing while its record is present, as `ninja -t clean`
  leaves it, is placed again.
- The program is a clone, or a copy where cloning is not possible,
  writable, with the time it was written. Never a hard link, so that
  nothing a driver does to it reaches the store. When the store is on
  another volume, it is a full copy; the response reports the bytes.
- The record and lock stay when the program is removed or the request
  dropped; neither Ninja's `-t clean` nor `-t cleandead` knows them. Each
  recipe's clean removes `.NAME.andlang` and `.NAME.andlang-lock`.

The threat model is a cooperating driver run by the same user. Exclusive
creation and the symbolic-link checks keep andlang-build from writing
through a link left at one of its names; they do not stop another process
of the same user from swapping a parent directory between check and use.

### Times

The response is dated two seconds before step 7 began, taken from the
file system: andlang-build creates a file beside the response then and
reads its time, and a note is added if that time and the clock differ by
more than two seconds. Step 7 found nothing read had changed up to that
moment, so any later edit is newer than the response, on file systems
with two-second times and with makes that compare whole seconds. A source
on a file system whose clock differs from the response's by more than
two seconds can defeat this. The depfile's time is never compared and is
not set. The program is dated when it is written, so whatever is built
from it is rebuilt after it changes. A program that replaces one
andlang-build placed is dated in a later whole second than the one it was
written in, the request waiting for the file system's clock to pass it:
make 3.81, as macOS ships it, compares whole seconds, and a copy of the
old program made in the same second as the new one is placed would
otherwise look up to date. `tests/drivers` found this with CMake's
Makefile generator, in 2 of 12 quick edits. The costs: make may run a
request up to two more times after a build, each one all hits, and a
request that replaces a program takes up to a second longer.

### The response

`RESPONSE.json` exists only after a request that succeeded; one that
failed writes `RESPONSE.json.failed`, so make never takes a failed
request's response as up to date. Each is written to a temporary name,
dated and renamed; the parent is created if missing. Two requests writing
one response at once is a driver error.

```json
{
  "version": 1,
  "status": 0,
  "toolchain": "5d0e...",
  "read": ["/abs/app/andlang.toml", "/abs/app/src", "/abs/app/src/main.and", "..."],
  "programs": [
    {"name": "app", "status": "ok",
     "placed": {"path": "/abs/build/bin/app", "sha256": "...", "size": 41784, "copied_bytes": 41784, "unchanged": false},
     "steps": [
       {"kind": "emit-c", "label": "", "key": "1f0e...", "outcome": "hit",
        "timings": {"wait_ns": 0, "tool_ns": 0, "cpu_ns": 0, "max_rss_bytes": 0}},
       {"kind": "cc-compile", "label": "unit-0000.c", "key": "...", "outcome": "built",
        "timings": {"wait_ns": 1200, "tool_ns": 130000000, "cpu_ns": 120000000, "max_rss_bytes": 31000000}}
     ]}
  ],
  "notes": ["collected 3 results, 1.2 MB"]
}
```

- `read` lists, as absolute paths, normalized, and only those that exist:
  each package's `andlang.toml`, `src` and every directory under it, every
  `.and` file under it whose name does not begin with `.`; every header the
  units include, the system's too; and the link's library files. A header or
  library that would be used instead if it were made is listed as its
  nearest existing ancestor, whose time changes when the file or the first
  missing directory above it is made. So is a library directory that does
  not exist. The headers are those in the keys of the compiles
  (`build-v0.md` says how they are found, and what is not known of one named
  through a macro). For each generator: its `generate.toml`, its program,
  the directories of `PATH` up to the one that has it when it is named
  without a path (or the nearest existing ancestor of one), since a program
  added to one may come first; its declared input files, and its directory
  and every directory under it but `target`, whose times change when a file
  a glob could match is added or removed. For each Cargo package: its
  directory, every file in it that the provider hashes (all but `target` and
  `.git` at the top) and the directories holding them; and the program's
  `andlang.cargo.lock`, if it has one. A missing path would make every build
  run the request again. The C compiler, the linker and the andlang
  toolchain are not listed: the stamp covers them.
- `always_run` lists why the request must run on every build, and is empty
  when it need not: a generator with `cache = false`, whose inputs are not
  declared, one that reads a variable (`[inputs] env`), which a depfile
  cannot name, or one whose program is found on `PATH` past a directory
  whose name a depfile cannot hold; a C header that tests for another
  through a macro, since its name is then not known; and any `cargo`
  provider, since the Rust toolchain (rustup can change it per directory)
  and the variables Cargo
  reads are not in the toolchain stamp. A Cargo package whose library is
  stored is a hit on each run, with no Cargo process; one Cargo builds on
  every build anyway (the ordinary fallback, `docs/design/cargo.md`) is
  unchanged by this. Step 7 does not check a Cargo package's files
  again: an edit made while the request ran is built by the next build,
  which runs the request. The depfile then makes every build run it (below);
  a driver run with `--no-depfile` must do so itself. The steps are hits
  when nothing changed, and an unchanged program is left alone, so what
  depends on it is not rebuilt.
- `outcome` is `hit`, `built` or `waited`; `damaged` says why a stored
  result found could not be used.
- The program's `status` is `ok` or `failed`. A failed one has `reason`
  and `message`, and for reason `diagnostics`, `diagnostics`: the
  compiler's output as text, in the requested format. A path in it is
  made absolute when it is the root package's `src/...`; a dependency's
  files are named `src/...` without their package, because the compiler
  does not say which.
- A request refused before the program runs has a top-level `reason` and
  `message`, and `programs` empty.
- `notes` has what a build prints that is not a diagnostic.

| Exit status | When | `reason` |
|---|---|---|
| 0 | the program was built and placed | |
| 1 | the Andlang compiler reported errors in a package | `diagnostics` |
| 2 | the request is malformed or names a path it must not | `bad-request` |
| 2 | the toolchain is not the one the stamp names | `toolchain` |
| 2 | a provider, target or `CC` version 1 does not support | `unsupported` |
| 2 | what was read kept changing over three tries | `changed` |
| 2 | the compiler failed other than by diagnostics | `compiler-failed` |
| 2 | a C tool failed | `tool-failed` |
| 2 | the program could not be placed | `place` |
| 2 | the store failed | `store-failed` |
| 3 | the compiler does not yet handle a form a package uses | `not-ported` |
| 2 | anything else, such as a relative library directory | `failed` |

These are a build's statuses. A panic (101) or a signal writes no
response. When the response cannot be written, the status is 2 and the
reason goes to standard error. A driver treats any other status, or a
missing response, as a failure with no reason.

### The depfile

`RESPONSE.json.d`, after a request that succeeded, which Make, Ninja 1.10
or later (`deps = gcc`) and CMake (`DEPFILE`) read:

- one rule whose target is the response path as it was given, and whose
  prerequisites are the response's `read` list;
- an empty rule for each prerequisite, as `gcc -MP` writes, so that a
  removed one does not stop make;
- when `always_run` is not empty, `RESPONSE.json.always` as one more
  prerequisite. andlang-build never makes it and removes it at step 5, so
  Make, with its empty rule, takes it as remade, and Ninja takes the
  missing input as dirty: both run the request on every build. The
  recipes need no change for it.

Paths may hold letters, digits, non-ASCII UTF-8, `.`, `_`, `/`, `+`,
`,`, `@`, `~`, `-`, and space, written `\ `. Make reads `=`, `;`, `|`,
`%`, `(`, `#` and `:` as syntax, and Ninja 1.13 splits a path at `|`,
`;`, `*`, `<`, `>`, `^`, `` ` `` and a tab, so any other byte is refused,
naming the path; `--no-depfile` lifts that.

Every `src` directory is a prerequisite, so adding or removing a source
changes a prerequisite's time. An editor writing temporary files there
makes the next build run the request; its steps hit.

## Recipes

Each recipe makes a stamp with `--describe --output`, in the same
environment as the request, and passes it with `--expect`. A driver that
builds a library the program links makes the request depend on it. A
debug program placed by version 1 cannot be debugged with source lines on
macOS, because it has no dSYM; `andlang build --dsym` makes one.

- **Ninja 1.10 or later:**
  ```ninja
  rule describe
    command = andlang action --describe --output $out
    restat = 1
  rule andlang
    command = andlang action --expect toolchain.stamp $in $out
    deps = gcc
    depfile = $out.d
    restat = 1
  build always: phony
  build toolchain.stamp: describe | always
  build app.response.json | bin/app: andlang app.request.json | toolchain.stamp
  ```
  The program is an implicit output, so `$out` is the response alone.
  Ninja passes on a parent make's jobserver but has none of its own; the
  store's job slots limit the tools of all requests together.
- **Make 3.81 or later:**
  ```make
  .PHONY: always
  toolchain.stamp: always
  	andlang action --describe --output $@
  app.response.json: app.request.json toolchain.stamp
  	+andlang action --expect toolchain.stamp $< $@
  bin/app: app.response.json always
  	@test -f $@ || { rm -f app.response.json; $(MAKE) app.response.json; }
  -include app.response.json.d
  clean:
  	rm -f app.response.json app.response.json.d bin/app bin/.app.andlang bin/.app.andlang-lock
  ```
  `+` passes make's jobserver on, and also runs the request under
  `make -n`. The program's rule depends on `always`, so make looks at the
  program again after the request, rebuilds what depends on it when it
  changed, and restores a deleted program.
- **CMake**, tested with 3.31.10 and 4.2.3, Ninja and Unix Makefiles
  (GNU Make 3.81). `JOB_SERVER_AWARE` requires CMake 3.28 or later.
  ```cmake
  set(andlang_dir ${CMAKE_CURRENT_BINARY_DIR}/andlang/$<CONFIG>)
  set(andlang_stamp ${CMAKE_CURRENT_BINARY_DIR}/toolchain.stamp)
  set(andlang_env env CC=${CMAKE_C_COMPILER})
  set(andlang_release $<IF:$<CONFIG:Release,RelWithDebInfo,MinSizeRel>,true,false>)
  file(GENERATE OUTPUT ${andlang_dir}/app.request.json CONTENT
    "{\"version\": 1, \"programs\": [{\"package\": \"${CMAKE_CURRENT_SOURCE_DIR}/app\", \"name\": \"app\", \"out_dir\": \"bin\", \"profile\": {\"release\": ${andlang_release}, \"test\": false}}]}\n")
  set(andlang_make_version "")
  if(CMAKE_VERSION VERSION_LESS 4 AND CMAKE_GENERATOR STREQUAL "Unix Makefiles")
    execute_process(COMMAND "${CMAKE_MAKE_PROGRAM}" --version
      OUTPUT_VARIABLE andlang_make_version ERROR_QUIET)
  endif()
  if(andlang_make_version MATCHES "^GNU Make")
    # Let Make read the current depfile. CMake 3 keeps deleted prerequisites.
    file(GENERATE OUTPUT ${andlang_dir}/app.make CONTENT [=[
  app.response.json: app.request.json toolchain.stamp app.make ; +andlang action --expect toolchain.stamp $< $@
  # Restore either missing output even when the response is up to date.
  ifneq ($(words $(wildcard bin/app app.response.json.d)),2)
  .PHONY: app.response.json
  endif
  -include app.response.json.d
  ]=])
    add_custom_target(app ALL
      BYPRODUCTS ${andlang_dir}/app.response.json ${andlang_dir}/bin/app
        ${andlang_dir}/app.response.json.d ${andlang_dir}/toolchain.stamp
      WORKING_DIRECTORY ${andlang_dir}
      JOB_SERVER_AWARE TRUE
      COMMAND ${andlang_env} andlang action --describe --output toolchain.stamp
      COMMAND ${andlang_env} ${CMAKE_MAKE_PROGRAM} -f app.make
      VERBATIM)
  else()
    add_custom_target(andlang_toolchain
      BYPRODUCTS ${andlang_stamp}
      COMMAND ${andlang_env} andlang action --describe --output ${andlang_stamp}
      VERBATIM)
    add_custom_command(
      OUTPUT ${andlang_dir}/app.response.json ${andlang_dir}/bin/app
      DEPENDS ${andlang_dir}/app.request.json ${andlang_stamp}
      DEPFILE ${andlang_dir}/app.response.json.d
      JOB_SERVER_AWARE TRUE
      COMMAND ${andlang_env} andlang action --expect ${andlang_stamp}
        ${andlang_dir}/app.request.json ${andlang_dir}/app.response.json
      VERBATIM)
    add_custom_target(app ALL DEPENDS ${andlang_dir}/app.response.json ${andlang_dir}/bin/app)
    add_dependencies(app andlang_toolchain)
  endif()
  ```
  With Unix Makefiles, CMake 3 keeps prerequisites that the depfile has
  dropped. Deleting a source then runs the request on every later build.
  For GNU Make the `app` target above runs a submake in the configuration
  directory instead. It reads the current depfile on each invocation and
  runs the request if the program or depfile is missing. `JOB_SERVER_AWARE` passes
  the jobserver to the submake, and `+` passes it to the request.

  Ninja and CMake 4 use `DEPFILE` directly. The program is an `OUTPUT`
  there so the Makefile generator has a rule that restores it. CMake 3
  with other makes still has the extra requests. A target in another directory
  that uses the program names it by its absolute path and adds
  `add_dependencies(that app)`. The command runs `env`, not `cmake -E
  env`, which on macOS closes make's jobserver pipe. `SDKROOT` and
  `MACOSX_DEPLOYMENT_TARGET` from `CMAKE_OSX_SYSROOT` and
  `CMAKE_OSX_DEPLOYMENT_TARGET` go in `andlang_env`. The request is
  written by `file(GENERATE)`, which evaluates `andlang_release` for each
  configuration; a source directory whose path holds `"` or `\` would
  need escaping, which this does not do.

## Behaviour shared with builds

- **Concurrency.** Producer locks and job slots apply as in a build: two
  requests, or a request and a build, asking for one key build it once.
- **Pins and use.** Every result a request uses is pinned until it ends,
  and marked as used when it succeeds.
- **Collection.** A store short of its free-space reserve is collected
  before the request; at step 8, the store is collected if none was within
  5 minutes, without waiting for one another process holds.
- **Trace.** A request writes no `build.json`; `explain` and `ledger` do
  not see it. The response carries the keys and timings.
- **Warnings** are not kept, in a build or here.
- **Cancellation.** Only andlang-build publishes, so nothing a killed
  request's tools produce is stored. Its temporary files go at the next
  placement of the same program, its pins and staging with collection.

## Not in version 1

- Windows, Bazel, and targets other than the host.
- More than one program per request.
- Separate steps: placing the C or the objects, compiling some units only,
  an archive, and linking Andlang code into a C or C++ target.
- Generated packages of other packages than the root, as in a build.
- Listing the Rust toolchain in the stamp, so that a program with a
  stored Cargo package need not run on every build.
- `check`, `test` and `dsym` as kinds.
- Library files declared by the driver. A library the project builds is
  found on the search path the driver sets (an absolute `LIBRARY_PATH` or
  `-L` in `CC`), and is in the link key and in `read`.
- Requiring `andlang.lock`; `andlang lock --check` checks it in CI.
- Key texts in the response; `andlang explain` shows a build's.

## Tests

`tests/cli`, a new section:

1. `--describe` parses; its `target` is a build trace's; `--output` leaves
   an unchanged stamp alone; a stamp from another `CC` is refused, naming
   the C compiler; a stamp of another format is refused.
2. `andlang build` a package, then a request in the same environment, its
   `out_dir` under the package directory but outside `src` and
   `target/andl`: every outcome is `hit`, the keys equal the trace's, the
   program runs, is writable and has one link, and the response is dated
   at least 2 seconds before the program.
3. The same request again: all hits, and the program's time and inode do
   not change.
4. An edit within a comment's text: emit-c builds, compile and link hit,
   and the program is untouched. An edit to the code: the program shows it
   and is newer, and the depfile names the source and `src`.
5. Refused, each with its reason, nothing placed, and
   `RESPONSE.json.failed` written where it may be: the response path equal
   to the request's; the program inside `src`, including by `new/../src`;
   the program under `target/andl`; the response at the record's name; a
   file of the user's at the program's name; a record naming another
   program; a record whose inode is not the program's; a symbolic link as
   `out_dir`; an unknown field; two programs; a `name` of `..` and
   `app.exe`; an `--expect` stamp of another toolchain; `CC` with
   `--target`; a source path with `=`; a
   relative `LIBRARY_PATH`.
14. A program with a generated package: the generator runs first, `read`
    lists its declaration, script, declared input and directories but not
    an undeclared file, nothing is laid out under the package's
    `target/andl/gen`, and `always_run` is empty. A declared input
    changed: the generator runs again. One edited while the C compiler
    runs: the request starts again and builds the edit. A generator with
    `[inputs] env`, and one with `cache = false`: `always_run` says why and
    the depfile names `RESPONSE.json.always`, which does not exist.
15. A program with a Cargo package without a `Cargo.lock` is not refused
    as unsupported; it fails in the provider, naming the file. In
    `tests/cargo` (section 19), where Cargo is installed: after a build, a
    request is all hits and starts no Rust tool; `read` lists the Rust
    package's files; `always_run` names the Cargo packages and the
    depfile names `RESPONSE.json.always`; after a Rust edit, the request
    runs Cargo and the program shows the edit.
6. A source edited while a request runs, once while emit-c runs and once
   while the C compiler runs (wrappers that edit it the first time): the
   request starts again, succeeds, and the program is built from the new
   text. A wrapper that edits it every time: reason `changed` after three
   tries, no `RESPONSE.json`.
7. A request killed while placing, once after creating its temporary file
   and once between the record's rename and the program's (the test-only
   variable `ANDLANG_TEST_PLACE_STOP`, `temporary` or `record`, makes
   andlang-build exit there as a kill would), then again: the program is
   placed and its record matches it.
8. A compile error: status 1, the diagnostics on standard error and in
   `RESPONSE.json.failed` with the root package's paths absolute, nothing
   stored, no `RESPONSE.json`.
9. A C compiler wrapper that fails: status 2, `tool-failed`.
10. Two requests at once for the same keys, with separate `out_dir`s and
    responses, and a C compiler wrapper that waits: one builds, the other
    reports `waited` or `hit`. Two placing one program at once: the
    second fails with `place`.
11. The program removed while its record stays: the next request places it
    again. A program hard-linked by hand: replaced, not trusted.
12. `read` names a missing library directory's nearest existing ancestor,
    not the directory.
13. Paths with a space and a non-ASCII character.

`tests/drivers`, run where the tools exist: the Ninja, Make and CMake
recipes (CMake with its Ninja and Makefile generators, with and without a
build type, and with a consumer in another directory), each building a
program and a copy of it made by another rule. Each checks a clean first
build; that the copy changes after editing a source, adding one, removing
one, changing a `CC_KEYED` value, rebuilding a library on `LIBRARY_PATH`,
and after a failed request followed by a fix; that a deleted program is
restored; that a comment-only edit leaves the copy alone under Ninja; that
a source edited during the request is built by the end of the next build;
that make's jobserver reaches the request (it runs more than one compile
under `make -j4`); and, under Ninja, and under make once 2 seconds have
passed, that a build with nothing changed runs no request. The program
uses a generated package: a change to its declared input reaches the
copy, an edit to an undeclared file in its directory runs no request,
and with `[inputs] env` every build runs the request. After removing a
source and letting the response time settle, another unchanged build
must leave the copy correct and run no request. CMake 3 with a non-GNU
make checks only the copy in this case. With GNU Make the CMake 3 test
also removes just the depfile and checks that the next build restores it.
A generator found on `PATH` is replaced by one installed in a directory
searched earlier, then by a change of `PATH`; the copy follows
both, and a build with nothing changed runs no request. A library added to
an empty directory that the link searches first is linked by the next build.
The tool versions are
recorded with the results.

Negative controls: placing by hard link fails 2 and 11; backdating the
program fails the drivers' copy case; rewriting an unchanged program
fails 3; skipping step 7 fails 6 and the drivers' edit-during case;
failing on emit-c's change instead of starting again fails 6; writing the
record after the program fails 7; removing the old response before the
checks fails 5's first case; listing missing directories in `read` fails
12; leaving `src` directories out of the depfile fails the drivers'
added-source case; leaving a generator's files out of `read` fails 14
and the drivers' generator-input case; skipping the generators' keys at
step 7 fails 14's edit case; leaving `RESPONSE.json.always` out of the
depfile fails 14 and the drivers' every-build case; laying generated
packages out under the package fails 14; leaving a Cargo package's files
out of `read` fails `tests/cargo` 19's `read` check; leaving out the
Cargo reason fails its `always_run` check.

## Documents

`docs/design/actions.md` (this, once settled), linked from
`dispatcher.md`, whose routing table gains `action` and whose table of
formats with their own versions gains the action protocol, the stamp and
the program record.
