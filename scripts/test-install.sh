#!/bin/sh
# Tests how scripts/install.sh replaces a prefix. The builds are stubs, so
# only the moves are tested; scripts/cli.sh does a real install.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/andlang-install.XXXXXX")
trap 'rm -rf "$work"' EXIT
failed=0
expect() {
    if [ "$1" = yes ]; then echo "  ok    $2"; else echo "  FAIL  $2"; failed=1; fi
}

repo="$work/repo"
mkdir -p "$repo/scripts" "$repo/out/bin" "$repo/third_party/andlang/stage0/std" "$repo/third_party/andlang/stage0/runtime" "$work/bin"
cp "$root/scripts/install.sh" "$root/scripts/compiler-layout.sh" "$root/scripts/installed-files.sh" "$repo/scripts/"
mkdir -p "$repo/lint/rules" "$repo/lint/rule-tests"
echo > "$repo/third_party/andlang/stage0/std/list.and"
# Runs $MEANWHILE, if set, as another program would during the builds.
printf '#!/bin/sh\neval "${MEANWHILE:-}"\n' > "$repo/scripts/bootstrap.sh"
printf '#!/bin/sh\nwhile [ "$1" != -o ]; do shift; done\necho new > "$2"\n' > "$repo/scripts/andlang"
chmod +x "$repo/scripts/bootstrap.sh" "$repo/scripts/andlang"
echo new > "$repo/out/bin/andlang"
echo new > "$repo/out/bin/andlang.rev"
echo "new $(cksum < "$repo/out/bin/andlang")" > "$repo/out/bin/andlang.sum"
real_mv=$(command -v mv)
# Fails to move a new tree into place.
cat > "$work/bin/mv" <<END
#!/bin/sh
case \$1 in *stage*) echo "mv: refused" >&2; exit 1 ;; esac
exec "$real_mv" "\$@"
END
chmod +x "$work/bin/mv"

previous() {
    rm -rf "$1"
    mkdir -p "$1/bin" "$1/lib/andlang"
    echo old > "$1/bin/andlang"
    echo old > "$1/lib/andlang/compiler"
}
holds() { [ "$(cat "$1/bin/andlang" 2> /dev/null)" = "$2" ]; }
answer() { if "$@"; then echo yes; else echo no; fi; }
# Runs a command that must succeed, showing its errors if it does not.
succeeds() {
    status=0
    "$@" > /dev/null 2> "$work/err" || status=$?
    expect "$([ "$status" = 0 ] && echo yes || echo no)" "the install succeeds"
    [ "$status" = 0 ] || cat "$work/err"
}
only_prefix() { [ "$(ls -A "$1")" = prefix ]; }

echo "1. Replacing an installation"
mkdir "$work/a"; previous "$work/a/prefix"
succeeds sh "$repo/scripts/install.sh" "$work/a/prefix"
expect "$(answer holds "$work/a/prefix" new)" "the new tree is in place"
expect "$(answer only_prefix "$work/a")" "nothing is left beside it"

echo "2. Directories an earlier installer with the same process ID left"
mkdir "$work/b"; previous "$work/b/prefix"
succeeds env P="$work/b/prefix" S="$repo/scripts/install.sh" sh -c '
    mkdir "$P.old.$$" "$P.stage.$$"
    echo keep > "$P.old.$$/kept"
    echo keep > "$P.stage.$$/kept"
    exec sh "$S" "$P"'
expect "$(answer holds "$work/b/prefix" new)" "the new tree is in place"
expect "$([ "$(cat "$work"/b/prefix.*/kept 2> /dev/null | wc -l | tr -d ' ')" = 2 ] && echo yes || echo no)" "both are untouched"

echo "3. A prefix with a trailing slash"
mkdir "$work/c"; previous "$work/c/prefix"
succeeds sh "$repo/scripts/install.sh" "$work/c/prefix/"
expect "$(answer holds "$work/c/prefix" new)" "the new tree is in place"
expect "$(answer only_prefix "$work/c")" "nothing is left beside it"

echo "4. A new tree that cannot be moved into place"
mkdir "$work/d"; previous "$work/d/prefix"
status=0
PATH="$work/bin:$PATH" sh "$repo/scripts/install.sh" "$work/d/prefix" > /dev/null 2>&1 || status=$?
expect "$([ "$status" != 0 ] && echo yes || echo no)" "the install fails"
expect "$(answer holds "$work/d/prefix" old)" "the previous tree is back"
expect "$(answer only_prefix "$work/d")" "nothing is left beside it"

echo "5. A signal once the new tree is in place"
mkdir "$work/e" "$work/signal"; previous "$work/e/prefix"
cat > "$work/signal/mv" <<END
#!/bin/sh
"$real_mv" "\$@" || exit
case \$1 in *stage*) kill -TERM "\$PPID" ;; esac
END
chmod +x "$work/signal/mv"
succeeds env PATH="$work/signal:$PATH" sh "$repo/scripts/install.sh" "$work/e/prefix"
expect "$(answer holds "$work/e/prefix" new)" "the new tree is in place"
expect "$(answer only_prefix "$work/e")" "nothing is left beside it"

echo "6. Another program that makes the prefix just before the last move"
mkdir "$work/f" "$work/race"; previous "$work/f/prefix"
cat > "$work/race/mv" <<END
#!/bin/sh
case \$1 in *stage*) [ -e "\$2" ] || { mkdir -p "\$2/bin"; echo other > "\$2/bin/andlang"; } ;; esac
exec "$real_mv" "\$@"
END
chmod +x "$work/race/mv"
status=0
PATH="$work/race:$PATH" sh "$repo/scripts/install.sh" "$work/f/prefix" > /dev/null 2>&1 || status=$?
expect "$([ "$status" != 0 ] && echo yes || echo no)" "the install fails"
expect "$(answer holds "$work/f/prefix" other)" "the other program's tree is untouched"
expect "$([ "$(ls -A "$work/f/prefix")" = bin ] && echo yes || echo no)" "nothing is added to it"
expect "$([ "$(cat "$work"/f/prefix.install.*/old/bin/andlang 2> /dev/null)" = old ] && echo yes || echo no)" "the previous tree is kept"

mkdir "$work/killed" "$work/kill"; previous "$work/killed/prefix"; chmod 700 "$work/killed/prefix"
cat > "$work/kill/mv" <<END
#!/bin/sh
"$real_mv" "\$@" || exit
case \$2 in */old) kill -KILL "\$PPID" ;; esac
END
chmod +x "$work/kill/mv"
{ PATH="$work/kill:$PATH" sh "$repo/scripts/install.sh" "$work/killed/prefix"; } > /dev/null 2>&1 || true
status=0
sh "$repo/scripts/install.sh" "$work/killed/prefix" > /dev/null 2> "$work/err" || status=$?
aside=$(echo "$work"/killed/prefix.install.*/old)
expect "$([ "$status" = 2 ] && [ ! -e "$work/killed/prefix" ] && grep -Fq "$aside" "$work/err" && answer holds "$aside" old || echo no)" "after an install killed between its moves, the next one names the previous tree"
mv "$aside" "$work/killed/prefix"
succeeds sh "$repo/scripts/install.sh" "$work/killed/prefix"
case $(ls -ld "$work/killed/prefix") in drwx------*) private=yes ;; *) private=no ;; esac
expect "$private" "moved back, it is replaced and stays private"

mkdir "$work/both"; previous "$work/both/prefix"
status=0
MEANWHILE="mkdir '$work/both/prefix.install.other'; mv '$work/both/prefix' '$work/both/prefix.install.other/old'" sh "$repo/scripts/install.sh" "$work/both/prefix" > /dev/null 2>&1 || status=$?
expect "$([ "$status" = 1 ] && [ ! -e "$work/both/prefix" ] && answer holds "$work/both/prefix.install.other/old" old || echo no)" "an install does not fill the gap between another's moves"

echo "7. A prefix that holds something else"
mkdir -p "$work/g/prefix/bin"; echo keep > "$work/g/prefix/bin/unrelated"
status=0
sh "$repo/scripts/install.sh" "$work/g/prefix" > /dev/null 2>&1 || status=$?
expect "$([ "$status" = 2 ] && echo yes || echo no)" "the install is refused"
expect "$([ "$(cat "$work/g/prefix/bin/unrelated" 2> /dev/null)" = keep ] && echo yes || echo no)" "its files are untouched"
mkdir -p "$work/h/prefix"
succeeds sh "$repo/scripts/install.sh" "$work/h/prefix"
expect "$(answer holds "$work/h/prefix" new)" "an empty directory is replaced"

mkdir "$work/i"; previous "$work/i/real"; ln -s real "$work/i/prefix"
status=0
PATH="$work/bin:$PATH" sh "$repo/scripts/install.sh" "$work/i/prefix" > /dev/null 2>&1 || status=$?
expect "$([ "$status" != 0 ] && echo yes || echo no)" "an install over a relative link fails when the move does"
expect "$([ -L "$work/i/prefix" ] && answer holds "$work/i/prefix" old || echo no)" "the link is back"

echo "8. Two first builds of the compiler at once"
two="$work/two"
mkdir -p "$two/scripts" "$two/third_party/andlang/bootstrap" "$two/third_party/andlang/stage0/std" "$two/third_party/andlang/stage0/runtime" "$work/slow"
cp "$root/scripts/bootstrap.sh" "$root/scripts/compiler-layout.sh" "$two/scripts/"
echo > "$two/third_party/andlang/bootstrap/andlang.c"
printf '#!/bin/sh\n' > "$two/scripts/andlang"
printf '#!/bin/sh\necho pinned\n' > "$work/slow/git"
# Each compiler takes a second to write its output.
cat > "$work/slow/cc" <<'END'
#!/bin/sh
while [ "$1" != -o ]; do shift; done
printf '#!/bin/sh\nwhile [ "$1" != -o ]; do shift; done\necho "#!/bin/sh" > "$2"; sleep 1; echo "# whole" >> "$2"; chmod +x "$2"\n' > "$2"
chmod +x "$2"
END
chmod +x "$two/scripts/andlang" "$work/slow/git" "$work/slow/cc"
PATH="$work/slow:$PATH" CC=cc sh "$two/scripts/bootstrap.sh" > /dev/null 2> "$work/err1" &
first=$!
sleep 0.5
s2=0; PATH="$work/slow:$PATH" CC=cc sh "$two/scripts/bootstrap.sh" > /dev/null 2> "$work/err2" || s2=$?
s1=0; wait "$first" || s1=$?
expect "$([ "$s1$s2" = 00 ] && echo yes || echo no)" "both succeed"
[ "$s1$s2" = 00 ] || cat "$work/err1" "$work/err2"
expect "$([ "$(cat "$two/out/bin/andlang")" = "#!/bin/sh
# whole" ] && echo yes || echo no)" "the compiler is whole"
expect "$([ "$(ls "$two/out/bin" | tr '\n' ' ')" = "andlang andlang.rev andlang.sum " ] && echo yes || echo no)" "no partial file is left"

echo "9. Files that are not the toolchain's, at any depth"
kept() { [ "$(cat "$1" 2> /dev/null)" = keep ]; }
n=0
for file in bin/andlang/mine lib/andlang/mine lib/andlang/andlang-mine lib/andlang/std/mine/notes bin \
    lib/andlang/std/mine.and lib/andlang/runtime/mine.h lib/andlang/lint/mine lib/andlang/lint/rules/mine.yml \
    lib/andlang/std/private.and lib/andlang/runtime/local.h lib/andlang/lint/private-key lib/andlang/lint/rules-extra/notes; do
    n=$((n + 1))
    mkdir -p "$(dirname "$work/j$n/prefix/$file")"
    echo keep > "$work/j$n/prefix/$file"
    status=0
    sh "$repo/scripts/install.sh" "$work/j$n/prefix" > /dev/null 2>&1 || status=$?
    expect "$([ "$status" = 2 ] && answer kept "$work/j$n/prefix/$file" || echo no)" "$file: refused and untouched"
done

# A later toolchain may lack a file that this one installed.
succeeds sh "$repo/scripts/install.sh" "$work/listed/prefix"
rm "$repo/third_party/andlang/stage0/std/list.and"
succeeds sh "$repo/scripts/install.sh" "$work/listed/prefix"
expect "$([ ! -e "$work/listed/prefix/lib/andlang/std/list.and" ] && echo yes || echo no)" "a file only the previous installation had is replaced"

echo "10. A file put in the prefix during the builds"
mkdir "$work/k"; previous "$work/k/prefix"
status=0
MEANWHILE="echo keep > '$work/k/prefix/mine'" sh "$repo/scripts/install.sh" "$work/k/prefix" > /dev/null 2>&1 || status=$?
expect "$([ "$status" != 0 ] && echo yes || echo no)" "the install fails"
expect "$(answer kept "$work/k/prefix/mine")" "the file is there"
expect "$(answer holds "$work/k/prefix" old)" "with the previous tree"
expect "$(answer only_prefix "$work/k")" "nothing is left beside it"
mkdir "$work/l"
status=0
MEANWHILE="mkdir '$work/l/prefix'; echo keep > '$work/l/prefix/mine'" sh "$repo/scripts/install.sh" "$work/l/prefix" > /dev/null 2>&1 || status=$?
expect "$([ "$status" != 0 ] && answer kept "$work/l/prefix/mine" || echo no)" "the same in a prefix that was not there before"

# Runs install.sh on $2 with the tools in $1 first on PATH.
with_tools() {
    status=0
    PATH="$1:$PATH" sh "$repo/scripts/install.sh" "$2" > /dev/null 2> "$work/err" || status=$?
}
mkdir "$work/no-awk" "$work/no-sed" "$work/no-find" "$work/late"
printf '#!/bin/sh\nexit 7\n' > "$work/no-awk/awk"
printf '#!/bin/sh\ncase "$*" in *"s/^/f /"*) exit 7 ;; esac\nexec "%s" "$@"\n' "$(command -v sed)" > "$work/no-sed/sed"
printf '#!/bin/sh\ncase $PWD in */stage0/std) exit 7 ;; esac\nexec "%s" "$@"\n' "$(command -v find)" > "$work/no-find/find"
chmod +x "$work"/no-*/*
for tool in awk sed; do
    mkdir "$work/t-$tool"; previous "$work/t-$tool/prefix"; echo keep > "$work/t-$tool/prefix/mine"
    with_tools "$work/no-$tool" "$work/t-$tool/prefix"
    expect "$([ "$status" != 0 ] && answer kept "$work/t-$tool/prefix/mine" || echo no)" "a check whose $tool fails is no permission to replace the prefix"
done
mkdir "$work/t-find"; previous "$work/t-find/prefix"
with_tools "$work/no-find" "$work/t-find/prefix"
expect "$([ "$status" != 0 ] && answer holds "$work/t-find/prefix" old || echo no)" "a source that cannot be listed fails the install"
mkdir "$work/line"; previous "$work/line/prefix"
odd="$work/line/prefix/bin/andlang
"
echo keep > "$odd"
with_tools "$work/no-such" "$work/line/prefix"
expect "$([ "$status" = 2 ] && answer kept "$odd" || echo no)" "a name that ends with a newline is not the name without it"
# Writes to the previous tree after its last check, as a program that has it
# open can.
cat > "$work/late/mv" <<END
#!/bin/sh
case \$1 in *stage*) echo keep > "\$(dirname "\$1")/old/mine" ;; esac
exec "$real_mv" "\$@"
END
chmod +x "$work/late/mv"
mkdir "$work/open"; previous "$work/open/prefix"
with_tools "$work/late" "$work/open/prefix"
expect "$([ "$status" = 0 ] && answer holds "$work/open/prefix" new || echo no)" "a file added to the previous tree does not stop the install"
expect "$(if grep -q 'what is left' "$work/err"; then answer kept "$work"/open/prefix.install.*/old/mine; else echo no; fi)" "it is kept, and named"
succeeds sh "$repo/scripts/install.sh" "$work/version-only/prefix"
mkdir "$work/version-only/prefix/lib/andlang/lint"
echo keep > "$work/version-only/prefix/lib/andlang/lint/VERSION"
with_tools "$work/no-such" "$work/version-only/prefix"
expect "$([ "$status" = 2 ] && answer kept "$work/version-only/prefix/lib/andlang/lint/VERSION" || echo no)" "a lint file that no list names is refused"

mkdir "$work/pair"; previous "$work/pair/prefix"
status=0
MEANWHILE="echo other > '$repo/out/bin/andlang'" sh "$repo/scripts/install.sh" "$work/pair/prefix" > /dev/null 2>&1 || status=$?
echo new > "$repo/out/bin/andlang"
expect "$([ "$status" != 0 ] && answer holds "$work/pair/prefix" old || echo no)" "a compiler that is not the recorded revision's is not installed"

echo "11. A private installation"
mkdir "$work/m"; previous "$work/m/prefix"; chmod 700 "$work/m/prefix"
(umask 022; succeeds sh "$repo/scripts/install.sh" "$work/m/prefix"; exit "$failed") || failed=1
case $(ls -ld "$work/m/prefix") in drwx------*) private=yes ;; *) private=no ;; esac
expect "$private" "it stays private"

echo "12. A compiler that fails its first program, or is half published"
# The compiler that cc makes writes a compiler that exits with \$SMOKE.
cat > "$work/slow/cc" <<'END'
#!/bin/sh
while [ "$1" != -o ]; do shift; done
printf '#!/bin/sh\nwhile [ "$1" != -o ]; do shift; done\nprintf "#!/bin/sh\\nexit ${SMOKE:-0}\\n" > "$2"; chmod +x "$2"\n' > "$2"
chmod +x "$2"
END
# The old order ran the published compiler through this script.
printf '#!/bin/sh\nexec "$(dirname "$0")/../out/bin/andlang" "$@"\n' > "$two/scripts/andlang"
boot() { PATH="$1:$work/slow:$PATH" CC=cc sh "$two/scripts/bootstrap.sh" > /dev/null 2>&1; }
rm -rf "$two/out"
expect "$(if SMOKE=42 boot "$work/slow"; then echo no; else echo yes; fi)" "the build fails"
expect "$(if SMOKE=42 boot "$work/slow"; then echo no; else echo yes; fi)" "the next one does not take it as current"
mkdir "$work/norev"
cat > "$work/norev/mv" <<END
#!/bin/sh
case \$1 in *.rev) exit 1 ;; esac
exec "$real_mv" "\$@"
END
chmod +x "$work/norev/mv"
rm -rf "$two/out"
boot "$work/slow"
printf '#!/bin/sh\necho next\n' > "$work/slow/git"
expect "$(if boot "$work/norev"; then echo no; else echo yes; fi)" "a build for another revision stops before it records it"
printf '#!/bin/sh\necho pinned\n' > "$work/slow/git"
echo stale >> "$two/out/bin/andlang"
expect "$(if boot "$work/slow" && ! grep -q stale "$two/out/bin/andlang"; then echo yes; else echo no; fi)" "the first revision is built again"

mkdir "$work/overtaken"
cat > "$work/overtaken/mv" <<END
#!/bin/sh
"$real_mv" "\$@" || exit
case \$2 in */bin/andlang) echo other > "\$2" ;; esac
END
chmod +x "$work/overtaken/mv"
rm -rf "$two/out"
expect "$(if boot "$work/overtaken" || [ -e "$two/out/bin/andlang.rev" ]; then echo no; else echo yes; fi)" "another build's compiler is not recorded as this revision"
rm -rf "$two/out"
boot "$work/slow"

# A bootstrap for `next` stops before its moves while one for `pinned`
# finishes, then is killed once its compiler is in place.
mkdir "$work/crossed"
cat > "$work/crossed/mv" <<END
#!/bin/sh
case \$2 in
*/bin/andlang)
    printf '#!/bin/sh\necho pinned\n' > "$work/slow/git"
    PATH="$work/slow:$PATH" CC=cc sh "$two/scripts/bootstrap.sh" > /dev/null 2>&1 || exit
    echo "# next" >> "\$1"
    "$real_mv" "\$@"
    kill -KILL "\$PPID" ;;
*) exec "$real_mv" "\$@" ;;
esac
END
chmod +x "$work/crossed/mv"
printf '#!/bin/sh\necho next\n' > "$work/slow/git"
{ boot "$work/crossed"; } 2> /dev/null || true
expect "$([ "$(cat "$two/out/bin/andlang.rev")" = pinned ] && grep -q '^# next' "$two/out/bin/andlang" && echo yes || echo no)" "a killed build leaves its compiler beside another's revision"
expect "$(if boot "$work/slow" && ! grep -q '^# next' "$two/out/bin/andlang"; then echo yes; else echo no; fi)" "the next build does not take that pair as current"

mv "$two/out/bin/andlang" "$work/whole"; mkdir "$two/out/bin/andlang"
expect "$(if boot "$work/slow"; then echo no; else echo yes; fi)" "a directory in the compiler's place is refused"
expect "$([ -z "$(ls -A "$two/out/bin/andlang")" ] && echo yes || echo no)" "nothing is put inside it"

echo "13. The driver after a source is deleted or replaced by an older one"
drv="$work/drv"
mkdir -p "$drv/scripts" "$drv/cmd/andlang-build/src" "$drv/pkgs" "$drv/out/bin"
cp "$root/scripts/build-driver.sh" "$drv/scripts/build-driver.sh"
printf '#!/bin/sh\n' > "$drv/scripts/bootstrap.sh"
# "Compiles" by copying the source.
printf '#!/bin/sh\nfrom=$(dirname "$0")/../cmd/andlang-build/src/main.and\nwhile [ "$1" != -o ]; do shift; done\ncp "$from" "$2" && chmod +x "$2"\n' > "$drv/scripts/andlang"
chmod +x "$drv/scripts/bootstrap.sh" "$drv/scripts/andlang"
source="$drv/cmd/andlang-build/src/main.and"
echo one > "$source"; touch -t 202301010000 "$source"
touch -t 202301010000 "$drv/scripts/andlang"
sh "$drv/scripts/build-driver.sh"
before=$(ls -i "$drv/out/bin/andlang-build")
sh "$drv/scripts/build-driver.sh"
expect "$([ "$(ls -i "$drv/out/bin/andlang-build")" = "$before" ] && echo yes || echo no)" "an unchanged driver keeps its file"
echo two > "$source"; touch -t 202201010000 "$source"
sh "$drv/scripts/build-driver.sh"
expect "$([ "$(cat "$drv/out/bin/andlang-build")" = two ] && echo yes || echo no)" "an older source is built"
mkdir "$work/no-cmp"
printf '#!/bin/sh\nexit 2\n' > "$work/no-cmp/cmp"; chmod +x "$work/no-cmp/cmp"
before=$(ls -i "$drv/out/bin/andlang-build")
expect "$(if PATH="$work/no-cmp:$PATH" sh "$drv/scripts/build-driver.sh" 2> /dev/null; then echo no; elif [ "$(ls -i "$drv/out/bin/andlang-build")" = "$before" ]; then echo yes; else echo no; fi)" "a comparison that fails is not a difference"
chmod -x "$drv/out/bin/andlang-build"
sh "$drv/scripts/build-driver.sh"
expect "$([ -x "$drv/out/bin/andlang-build" ] && echo yes || echo no)" "a driver that cannot be run is replaced"
mkdir "$drv/other"; echo keep > "$drv/other/andlang-build"
rm "$drv/out/bin/andlang-build"; ln -s ../../other "$drv/out/bin/andlang-build"
expect "$(if sh "$drv/scripts/build-driver.sh" 2> /dev/null; then echo no; else answer kept "$drv/other/andlang-build"; fi)" "a link to a directory is refused and the directory untouched"
rm "$drv/out/bin/andlang-build"
sh "$drv/scripts/build-driver.sh"
rm "$source"
expect "$(if sh "$drv/scripts/build-driver.sh" 2> /dev/null; then echo no; else echo yes; fi)" "a missing source fails"

echo "14. Lint files that cannot be moved into place"
lint="$work/lint"
grammar="$lint/third_party/andlang/grammar/tree-sitter-andlang"
mkdir -p "$lint/scripts" "$grammar/src" "$lint/lint/rules" "$lint/lint/rule-tests" "$work/node" "$work/n/lib/andlang/lint"
cp "$root/scripts/install-lint.sh" "$root/scripts/installed-files.sh" "$lint/scripts/"
touch "$grammar/grammar.js" "$grammar/src/scanner.c"
printf '#!/bin/sh\n' > "$work/n/lib/andlang/andlang-build"; chmod +x "$work/n/lib/andlang/andlang-build"
echo old > "$work/n/lib/andlang/lint/VERSION"
for tool in node npm npx git; do printf '#!/bin/sh\necho stub\n' > "$work/node/$tool"; done
printf '#!/bin/sh\nwhile [ "$1" != -o ]; do shift; done\necho parser > "$2"\n' > "$work/node/cc"
chmod +x "$work"/node/*
status=0
PATH="$work/bin:$work/node:$PATH" sh "$lint/scripts/install-lint.sh" "$work/n" > /dev/null 2>&1 || status=$?
expect "$([ "$status" != 0 ] && [ "$(cat "$work/n/lib/andlang/lint/VERSION" 2> /dev/null)" = old ] && echo yes || echo no)" "the install fails and the previous files are back"
succeeds env PATH="$work/node:$PATH" sh "$lint/scripts/install-lint.sh" "$work/n"
expect "$(if grep -q '^generator stub' "$work/n/lib/andlang/lint/VERSION"; then echo yes; else echo no; fi)" "the new files are in place"
expect "$([ "$(ls "$work/n/lib/andlang" | tr '\n' ' ')" = "andlang-build lint " ] && echo yes || echo no)" "nothing is left beside them"

succeeds env PATH="$work/node:$PATH" sh "$lint/scripts/install-lint.sh" "$work/n"
lint_status() {
    status=0
    PATH="$work/node:$PATH" sh "$lint/scripts/install-lint.sh" "$1" > /dev/null 2>&1 || status=$?
}
for tool in git shasum; do
    mkdir "$work/no-$tool"
    printf '#!/bin/sh\nexit 7\n' > "$work/no-$tool/$tool"; chmod +x "$work/no-$tool/$tool"
    cp "$work/n/lib/andlang/lint/VERSION" "$work/version"
    status=0
    PATH="$work/no-$tool:$work/node:$PATH" sh "$lint/scripts/install-lint.sh" "$work/n" > /dev/null 2>&1 || status=$?
    expect "$([ "$status" != 0 ] && cmp -s "$work/version" "$work/n/lib/andlang/lint/VERSION" && echo yes || echo no)" "a failing $tool fails the install and the previous files stay"
done
mkdir "$work/n/lib/andlang/lint.install.other"
mv "$work/n/lib/andlang/lint" "$work/n/lib/andlang/lint.install.other/old"
lint_status "$work/n"
expect "$([ "$status" = 2 ] && [ ! -e "$work/n/lib/andlang/lint" ] && echo yes || echo no)" "files another run moved aside are not replaced"
mv "$work/n/lib/andlang/lint.install.other/old" "$work/n/lib/andlang/lint"
rmdir "$work/n/lib/andlang/lint.install.other"
cp -R "$work/n" "$work/lint-race"
status=0
PATH="$work/race:$work/node:$PATH" sh "$lint/scripts/install-lint.sh" "$work/lint-race" > /dev/null 2>&1 || status=$?
expect "$([ "$status" != 0 ] && [ "$(ls -A "$work/lint-race/lib/andlang/lint")" = bin ] && answer holds "$work/lint-race/lib/andlang/lint" other || echo no)" "a directory made just before the last move gets nothing"
expect "$(if cmp -s "$work/version" "$work"/lint-race/lib/andlang/lint.install.*/old/VERSION; then echo yes; else echo no; fi)" "the previous files are kept"
cp -R "$work/n" "$work/lint-killed"
{ TMPDIR="$work" PATH="$work/kill:$work/node:$PATH" sh "$lint/scripts/install-lint.sh" "$work/lint-killed"; } > /dev/null 2>&1 || true
status=0
PATH="$work/node:$PATH" sh "$lint/scripts/install-lint.sh" "$work/lint-killed" > /dev/null 2> "$work/err" || status=$?
aside=$(cd "$work/lint-killed/lib/andlang" && echo lint.install.*/old)
expect "$([ "$status" = 2 ] && [ ! -e "$work/lint-killed/lib/andlang/lint" ] && grep -Fq "$aside" "$work/err" && cmp -s "$work/version" "$work/lint-killed/lib/andlang/$aside/VERSION" && echo yes || echo no)" "after a run killed between its moves, the next one names the previous files"
mv "$work/lint-killed/lib/andlang/$aside" "$work/lint-killed/lib/andlang/lint"
succeeds env PATH="$work/node:$PATH" sh "$lint/scripts/install-lint.sh" "$work/lint-killed"
echo keep > "$work/n/lib/andlang/lint/mine"
lint_status "$work/n"
expect "$([ "$status" = 2 ] && answer kept "$work/n/lib/andlang/lint/mine" || echo no)" "a file that is not the installer's: refused and untouched"
rm -f "$work/n/lib/andlang/lint/mine"
mkdir "$work/swap" "$work/elsewhere"
cp -R "$work/n" "$work/swapped"
printf '#!/bin/sh\n[ -L "%s" ] || { mv "%s" "%s"; ln -s "%s" "%s"; }\necho stub\n' "$work/swapped/lib/andlang" "$work/swapped/lib/andlang" \
    "$work/swapped/lib/moved" "$work/elsewhere" "$work/swapped/lib/andlang" > "$work/swap/npm"
chmod +x "$work/swap/npm"
status=0
PATH="$work/swap:$work/node:$PATH" sh "$lint/scripts/install-lint.sh" "$work/swapped" > /dev/null 2>&1 || status=$?
expect "$([ "$status" != 0 ] && [ -z "$(ls -A "$work/elsewhere")" ] && cmp -s "$work/version" "$work/swapped/lib/moved/lint/VERSION" && echo yes || echo no)" "a directory that takes lib/andlang's name gets nothing"
chmod 700 "$work/n/lib/andlang/lint"
lint_status "$work/n"
case $(ls -ld "$work/n/lib/andlang/lint") in drwx------*) private=yes ;; *) private=no ;; esac
expect "$([ "$status" = 0 ] && echo "$private" || echo no)" "a private directory stays private"
for at in lib lib/andlang lib/andlang/lint; do
    rm -rf "$work/linked"
    cp -R "$work/n" "$work/linked"
    mv "$work/linked/$at" "$work/linked/real"
    echo keep > "$work/linked/real/mine"
    case $at in lib) to=real ;; lib/andlang) to=../real ;; *) to=../../real ;; esac
    ln -s "$to" "$work/linked/$at"
    lint_status "$work/linked"
    expect "$([ "$status" = 2 ] && [ -L "$work/linked/$at" ] && answer kept "$work/linked/real/mine" || echo no)" "$at as a relative link: refused and untouched"
done
ln -sfn nowhere "$work/linked/lib/andlang/lint"
lint_status "$work/linked"
expect "$([ "$status" = 2 ] && [ -L "$work/linked/lib/andlang/lint" ] && echo yes || echo no)" "a link that leads nowhere is kept"

echo "15. Reinstalling a toolchain with lint installed"
mkdir "$work/reinstall" "$work/no-lint-copy"
p="$work/reinstall/prefix"
previous "$p"
printf '#!/bin/sh\n' > "$p/lib/andlang/andlang-build"; chmod +x "$p/lib/andlang/andlang-build"
echo rule > "$lint/lint/rules/example.yml"
echo test > "$lint/lint/rule-tests/example.and"
succeeds env PATH="$work/node:$PATH" sh "$lint/scripts/install-lint.sh" "$p"
tree="$p/lib/andlang/lint"
chmod 700 "$tree"
cp -R "$tree" "$work/original-lint"
intact() {
    holds "$p" "$1" && only_prefix "$work/reinstall" && diff -r "$work/original-lint" "$tree" > /dev/null 2>&1
}
cat > "$work/no-lint-copy/cp" <<END
#!/bin/sh
case \$* in */lib/andlang/lint) exit 7 ;; esac
exec "$(command -v cp)" "\$@"
END
chmod +x "$work/no-lint-copy/cp"
with_tools "$work/no-lint-copy" "$p"
expect "$([ "$status" = 7 ] && answer intact old || echo no)" "a failed lint copy restores the toolchain and lint"
with_tools "$work/bin" "$p"
expect "$([ "$status" != 0 ] && answer intact old || echo no)" "a failed final move restores the toolchain and lint"
succeeds sh "$repo/scripts/install.sh" "$p"
expect "$(answer intact new)" "reinstalling replaces the toolchain but keeps lint"
case $(ls -ld "$tree" 2> /dev/null) in drwx------*) private=yes ;; *) private=no ;; esac
expect "$private" "the copied lint directory stays private"
succeeds sh "$repo/scripts/install.sh" "$p"
expect "$(answer intact new)" "a repeated reinstall keeps the same lint files"

# A toolchain and lint installed before either installer kept a list.
previous "$work/legacy"
legacy="$work/legacy/lib/andlang/lint"
mkdir -p "$legacy/rules"; echo parser > "$legacy/parser.so"
echo rule > "$repo/lint/rules/new.yml"
succeeds sh "$repo/scripts/install.sh" "$work/legacy"
succeeds sh "$repo/scripts/install.sh" "$work/legacy"
expect "$([ "$(cat "$legacy/parser.so" 2> /dev/null)" = parser ] && echo yes || echo no)" "lint from before the file lists survives both installs"
echo keep > "$legacy/rules/new.yml"
with_tools "$work/no-such" "$work/legacy"
expect "$([ "$status" = 2 ] && answer kept "$legacy/rules/new.yml" || echo no)" "the migrated list does not claim a rule only the checkout had"

# A writer with the old directory open adds a file after only_toolchain.
previous "$work/late-lint"
mkdir "$work/late-lint/lib/andlang/lint" "$work/add-rule"
cat > "$work/add-rule/cp" <<END
#!/bin/sh
for arg do
    case \$arg in */old/lib/andlang/lint) echo keep > "\$arg/mine" ;; esac
done
exec "$(command -v cp)" "\$@"
END
chmod +x "$work/add-rule/cp"
with_tools "$work/add-rule" "$work/late-lint"
expect "$([ "$status" != 0 ] && holds "$work/late-lint" old && answer kept "$work/late-lint/lib/andlang/lint/mine" || echo no)" "a file added during the lint copy stays with the previous toolchain"

[ "$failed" = 0 ] && echo "all expectations met"
exit "$failed"
