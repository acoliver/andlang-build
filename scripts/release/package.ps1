# Called from the parent of two pinned checkouts. All the shipped
# executables are built with the Andlang driver in cmd/distribute.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if ((git -C lang rev-parse HEAD) -ne $env:LANG_SHA -or
    (git -C tools rev-parse HEAD) -ne $env:TOOLS_SHA) { throw 'checkout mismatch' }
if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString() -ne $env:ARCH) {
    throw 'runner architecture changed'
}
function Get-PackageVersion($path) {
    $line = Select-String -Path "$path/andlang.toml" -Pattern '^version\s*=\s*"([^"]+)"\s*$'
    if ($line.Count -ne 1) { throw "missing or ambiguous version in $path" }
    $line.Matches[0].Groups[1].Value
}
$version = Get-PackageVersion tools/cmd/andlang
if ($version -ne (Get-PackageVersion tools/cmd/andlang-build)) { throw 'tool versions disagree' }
$compilerVersion = Get-PackageVersion lang/compiler
$ext = ''
# Resolve the std/runtime pair once, before any seed invocation, and
# ignore any stale ambient ANDLANG_STD_DIR / ANDLANG_RUNTIME_DIR.
. (Join-Path $pwd 'tools/scripts/release/compiler-layout.ps1')
Set-CompilerLayoutEnv -Checkout "$pwd/lang" | Out-Null
$flags = @('-std=c11', '-O1', '-w', '-fno-strict-aliasing', '-fwrapv', '-ffp-contract=off')
if ($IsWindows) {
    $ext = '.exe'
    $env:CC = 'gcc -Wl,--stack,33554432'
    gcc @flags '-Wa,-mbig-obj' '-Wl,--stack,33554432' lang/bootstrap/windows.c -o seed.exe
} else {
    cc @flags lang/bootstrap/andlang.c -o seed -lm
}
& "./seed$ext" build --release --error-format=short lang/compiler -o "stage2$ext"
& "./stage2$ext" build --release --error-format=short tools/cmd/distribute -o "distribute$ext"
Clear-CompilerLayoutEnv
& "./distribute$ext" $env:LANG_SHA
if ($IsWindows) { Remove-Item Env:CC }
@"
$env:NAME $env:BUILD_ID ($env:PLATFORM)
andlang $compilerVersion $env:LANG_SHA
andlang-build $version $env:TOOLS_SHA

Extract the whole tree and add bin to PATH. Keep lib next to bin.
Install a native C toolchain (cc on Unix, MinGW-w64 gcc on Windows).
Run andlang --version, then andlang build --release or andlang run
in a package containing andlang.toml and src/main.and.
"@ | Set-Content distribution/README.txt -Encoding utf8NoBOM

New-Item -ItemType Directory -Path archives
$base = "$pwd/archives/$env:NAME-$env:BUILD_ID-$env:PLATFORM"
$install = "$env:RUNNER_TEMP/installed toolchain"
New-Item -ItemType Directory -Path $install
if ($IsWindows) {
    Compress-Archive -Path distribution/* -DestinationPath "$base.zip"
    Expand-Archive -Path "$base.zip" -DestinationPath $install
} else {
    tar -czf "$base.tar.gz" -C distribution .
    tar -xzf "$base.tar.gz" -C $install
}
$tool = "$install/bin/andlang$ext"
$app = "$env:RUNNER_TEMP/hello package"
New-Item -ItemType Directory -Path "$app/src" -Force
Copy-Item lang/tests/run/hello.and "$app/src/main.and"
Set-Location $app
@'
[package]
name = "hello"
version = "0.1.0"
edition = "2027"
'@ | Set-Content andlang.toml -Encoding utf8NoBOM
# Installed smoke tests run with cleared paths: no ANDLANG_STD_DIR,
# ANDLANG_RUNTIME_DIR or ANDLANG_COMPILER from the packaging environment.
Clear-CompilerLayoutEnv
Remove-Item Env:ANDLANG_COMPILER -ErrorAction SilentlyContinue
$report = & $tool --version
$report
if (!$report[0].StartsWith("andlang $version,") -or !$report[1].Contains($env:LANG_SHA) -or
    ($report -match 'not installed')) { throw 'installed versions disagree' }
if ((& $tool run --release) -ne 'Hello, world!') { throw 'bad packaged toolchain' }
# The driver refuses the option by name before it needs Cargo. The plugin
# has to find `andlang` on PATH, as it does for a user.
$savedPath = $env:PATH
$env:PATH = "$install/bin" + [IO.Path]::PathSeparator + $env:PATH
Remove-Item Env:ANDLANG -ErrorAction SilentlyContinue
$PSNativeCommandUseErrorActionPreference = $false
$refused = & "$install/bin/cargo-andlang$ext" andlang test --bogus 2>&1 | Out-String
$refusedStatus = $LASTEXITCODE
$PSNativeCommandUseErrorActionPreference = $true
$env:PATH = $savedPath
if (!$refused.Contains('`andlang cargo test` does not take `--bogus`') -or $refusedStatus -ne 2) { throw "bad packaged cargo-andlang (exit status $refusedStatus): $refused" }
& $tool build --locked --release 2> warm.log
Get-Content warm.log
if (!(Select-String '^link +hit' warm.log)) { throw 'no cache hit after relocation' }
