# Shared layout resolver for the compiler checkout. Gate 7 moved std and
# runtime from stage0/std and stage0/runtime to std and runtime. Both
# layouts are accepted, and only a complete pair is used: the new pair
# together, or the old pair together.
#
# Dot-source this file, then call:
#
#   Resolve-CompilerLayout -Checkout <path>
#
# It returns a PSCustomObject with StdDir and RuntimeDir. It throws on
# every other combination of the four candidate directories (partial,
# duplicate and mixed layouts), so callers never pick a half pair or
# depend on a stale ANDLANG_STD_DIR / ANDLANG_RUNTIME_DIR.
function Resolve-CompilerLayout {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $Checkout
    )

    $newStd = Join-Path $Checkout 'std'
    $newRuntime = Join-Path $Checkout 'runtime'
    $oldStd = Join-Path (Join-Path $Checkout 'stage0') 'std'
    $oldRuntime = Join-Path (Join-Path $Checkout 'stage0') 'runtime'

    $hasNewStd = Test-Path -LiteralPath $newStd -PathType Container
    $hasNewRuntime = Test-Path -LiteralPath $newRuntime -PathType Container
    $hasOldStd = Test-Path -LiteralPath $oldStd -PathType Container
    $hasOldRuntime = Test-Path -LiteralPath $oldRuntime -PathType Container

    if ($hasNewStd -and $hasNewRuntime) {
        if ($hasOldStd -or $hasOldRuntime) {
            throw "$Checkout holds the new layout and part of the old layout (std and runtime alongside stage0/std and/or stage0/runtime)"
        }
        return [PSCustomObject]@{ StdDir = $newStd; RuntimeDir = $newRuntime }
    }
    if ($hasOldStd -and $hasOldRuntime) {
        if ($hasNewStd -or $hasNewRuntime) {
            throw "$Checkout holds the old layout and part of the new layout (stage0/std and stage0/runtime alongside std and/or runtime)"
        }
        return [PSCustomObject]@{ StdDir = $oldStd; RuntimeDir = $oldRuntime }
    }
    throw "$Checkout holds neither std and runtime nor stage0/std and stage0/runtime"
}

function Set-CompilerLayoutEnv {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $Checkout
    )

    $layout = Resolve-CompilerLayout -Checkout $Checkout
    $env:ANDLANG_STD_DIR = $layout.StdDir
    $env:ANDLANG_RUNTIME_DIR = $layout.RuntimeDir
    return $layout
}

function Clear-CompilerLayoutEnv {
    [CmdletBinding()]
    param()

    Remove-Item Env:ANDLANG_STD_DIR -ErrorAction SilentlyContinue
    Remove-Item Env:ANDLANG_RUNTIME_DIR -ErrorAction SilentlyContinue
}
