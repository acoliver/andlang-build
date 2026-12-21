# Focused tests for compiler-layout.ps1. Run with:
#   pwsh -NoProfile -File scripts/release/compiler-layout.Tests.ps1
# No Pester module is required; each case builds a private tree under
# $env:TEMP / $env:TMPDIR and cleans it up.
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $PSCommandPath
. (Join-Path $here 'compiler-layout.ps1')

$base = Join-Path ([System.IO.Path]::GetTempPath()) ("compiler-layout-tests-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $base | Out-Null

$failures = 0
function Check($name, $ok) {
    if ($ok) {
        Write-Host "PASS $name"
    } else {
        Write-Host "FAIL $name"
        $script:failures++
    }
}

# Build a checkout from a set of present candidate directories.
function New-Checkout($name, $present) {
    $root = Join-Path $base $name
    New-Item -ItemType Directory -Path $root | Out-Null
    foreach ($rel in $present) {
        New-Item -ItemType Directory -Path (Join-Path $root $rel) -Force | Out-Null
    }
    return $root
}

# Expect success with the given pair, regardless of stale ambient env.
function Expect-Ok($name, $present, $stdRel, $runtimeRel) {
    $root = New-Checkout $name $present
    $env:ANDLANG_STD_DIR = 'stale/std'
    $env:ANDLANG_RUNTIME_DIR = 'stale/runtime'
    try {
        $layout = Resolve-CompilerLayout -Checkout $root
        $ok = ($layout.StdDir -eq (Join-Path $root $stdRel)) -and
              ($layout.RuntimeDir -eq (Join-Path $root $runtimeRel))
        Check $name $ok
    } catch {
        Check "$name (unexpected throw: $_)" $false
    }
}

# Expect a throw for every non-complete or mixed combination.
function Expect-Throw($name, $present) {
    $root = New-Checkout $name $present
    $threw = $false
    try {
        $null = Resolve-CompilerLayout -Checkout $root
    } catch {
        $threw = $true
    }
    Check $name $threw
}

# The two valid combinations of the 16.
Expect-Ok 'new pair' @('std', 'runtime') 'std' 'runtime'
Expect-Ok 'old pair' @('stage0/std', 'stage0/runtime') 'stage0/std' 'stage0/runtime'

# All other 14 combinations must throw.
Expect-Throw 'neither' @()
Expect-Throw 'new std only' @('std')
Expect-Throw 'new runtime only' @('runtime')
Expect-Throw 'old std only' @('stage0/std')
Expect-Throw 'old runtime only' @('stage0/runtime')
Expect-Throw 'new std + old std' @('std', 'stage0/std')
Expect-Throw 'new std + old runtime' @('std', 'stage0/runtime')
Expect-Throw 'new runtime + old std' @('runtime', 'stage0/std')
Expect-Throw 'new runtime + old runtime' @('runtime', 'stage0/runtime')
Expect-Throw 'new pair + old std' @('std', 'runtime', 'stage0/std')
Expect-Throw 'new pair + old runtime' @('std', 'runtime', 'stage0/runtime')
Expect-Throw 'old pair + new std' @('stage0/std', 'stage0/runtime', 'std')
Expect-Throw 'old pair + new runtime' @('stage0/std', 'stage0/runtime', 'runtime')
Expect-Throw 'all four' @('std', 'runtime', 'stage0/std', 'stage0/runtime')

# Set-CompilerLayoutEnv overwrites stale ambient values.
$root = New-Checkout 'env-new' @('std', 'runtime')
$env:ANDLANG_STD_DIR = 'stale/std'
$env:ANDLANG_RUNTIME_DIR = 'stale/runtime'
$layout = Set-CompilerLayoutEnv -Checkout $root
Check 'Set-CompilerLayoutEnv sets env' ($env:ANDLANG_STD_DIR -eq (Join-Path $root 'std') -and
    $env:ANDLANG_RUNTIME_DIR -eq (Join-Path $root 'runtime') -and
    $layout.StdDir -eq $env:ANDLANG_STD_DIR)

# Clear-CompilerLayoutEnv removes both variables.
Clear-CompilerLayoutEnv
Check 'Clear-CompilerLayoutEnv clears env' (!(Test-Path Env:ANDLANG_STD_DIR) -and !(Test-Path Env:ANDLANG_RUNTIME_DIR))

Remove-Item -Recurse -Force $base -ErrorAction SilentlyContinue
if ($failures -gt 0) { throw "$failures compiler-layout test(s) failed" }
Write-Host "All compiler-layout tests passed"
