Part of #18 (#19). Filed from [acoliver/andlang-build](https://github.com/acoliver/andlang-build). Checked against 83de6800.

`compiler/src/loader.and` defaults `ANDLANG_STD_DIR` to `stage0/std`, and `compiler/src/emit_unit.and` defaults `ANDLANG_RUNTIME_DIR` to `stage0/runtime`. Both paths are relative to the current directory. Run from anywhere other than the repository root, the compiler cannot find either unless both variables are set.

The toolchain needs an installed compiler that works from any directory. I suggest the compiler look next to its own executable when the variables are unset, for example:

```
<prefix>/bin/andlang
<prefix>/lib/andlang/std/
<prefix>/lib/andlang/runtime/
```

The environment variables stay as overrides, and the repository-root behavior can stay as a further fallback so existing scripts and CI keep working. This needs the executable's own path, which is one small `std` item, `env.current_exe()` (`_NSGetExecutablePath` on macOS, `/proc/self/exe` on Linux, `GetModuleFileNameW` on Windows).

A related point for later: once stage0 is retired, `stage0/std` and `stage0/runtime` will be odd homes for the standard library. If you plan to move them, the installed layout above does not depend on where they live in the repository.

I can send a PR for both parts if you prefer. Otherwise the toolchain will set the two variables explicitly until this lands, so it does not block me.
