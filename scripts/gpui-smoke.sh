#!/usr/bin/env bash
# The GPUI Rgba::blend edit-loop smoke from the D025 build validation replay
# (acoliver/andlang#17 comment 7452385905), stripped to that one experiment.
# Everything in kit/ below is copied verbatim from the replay's bench.sh.
# The replay's own measurement conditions still apply: Rust 1.100.1 (the
# workflow pins it), four Cargo jobs, default self-hosted compiler build, and
# a development build of the fixture with debug info and incremental
# compilation off (set below). Offline after the lockfile hash checks.
# Two things differ from the original:
#   - gp_bridge.py's inline assertions fail the run on any wrong blend value,
#     any rebuilt Cargo unit during a provider edit and any mismatched caller
#     output, so a correctness failure exits nonzero; the summary step after
#     it adds the medians and enforces the caller-hash guarantee;
#   - the caller executable hash must be one value across every private
#     provider edit row, which the original run observed but never enforced.
set -euo pipefail

origin=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "$PWD/andlang-bench.XXXXXXXX")
cd "$work"
echo "Experiment directory: $work"
mkdir kit
cat >kit/blend.and <<'END_ANDLANG_FILE'
@export("av_blend")
extern "C" fn blend(r: f32,g: f32,b: f32,a: f32,x: f32,y: f32,z: f32,t: f32,rr: *mut f32,gg: *mut f32,bb: *mut f32,aa: *mut f32) {
    if x == -1.0 {
        unsafe { *rr = 0.25 }
        return
    }
    if t >= 1.0 {
        unsafe {
            *rr = x
            *gg = y
            *bb = z
            *aa = t
        }
    } else if t <= 0.0 {
        unsafe {
            *rr = r
            *gg = g
            *bb = b
            *aa = a
        }
    } else {
        unsafe {
            *rr = r * (1.0 - t) + x * t
            *gg = g * (1.0 - t) + y * t
            *bb = b * (1.0 - t) + z * t
            *aa = a
        }
    }
}
fn main() {}
END_ANDLANG_FILE
cat >kit/blend.rs <<'END_ANDLANG_FILE'
#[no_mangle]
pub unsafe extern "C" fn av_blend(r:f32,g:f32,b:f32,a:f32,x:f32,y:f32,z:f32,t:f32,rr:*mut f32,gg:*mut f32,bb:*mut f32,aa:*mut f32) {
    if x == -1.0 { *rr=0.25; return }
    let v=if t>=1.0 {(x,y,z,t)} else if t<=0.0 {(r,g,b,a)}
        else {((r*(1.0-t))+(x*t),(g*(1.0-t))+(y*t),(b*(1.0-t))+(z*t),a)};
    *rr=v.0; *gg=v.1; *bb=v.2; *aa=v.3;
}
END_ANDLANG_FILE
cat >kit/client.rs <<'END_ANDLANG_FILE'
use gpui::Rgba;
fn main() {
    let bg = Rgba{r:0.8,g:0.3,b:0.1,a:0.7};
    for i in 0..=256 {
        let t = i as f32 / 256.0;
        let fg = Rgba{r:0.2,g:0.5,b:0.9,a:t};
        let mix=|x:f32,y:f32| x*(1.0-t)+y*t;
        let expected=if t==1.0 {fg} else if t==0.0 {bg} else {Rgba{r:mix(bg.r,fg.r),g:mix(bg.g,fg.g),b:mix(bg.b,fg.b),a:bg.a}};
        assert_eq!(bg.blend(fg),expected);
    }
    println!("{}",bg.blend(Rgba{r:-1.0,..bg}).r);
}
END_ANDLANG_FILE
cat >kit/gp_bridge.py <<'END_ANDLANG_FILE'
"""Replace one actual private method body. All work is in a disposable pinned checkout."""
import os,subprocess as sp,time,hashlib,json,shutil
from pathlib import Path as P
k=P(__file__).resolve().parent
p=P('gtest').resolve()
n=P('colorlib').resolve();n.mkdir(exist_ok=True)
exe=p/'target/debug/fixture'
f=P('gp/crates/gpui/src/color.rs')
old=f.read_text()
main=p/'src/main.rs';old_main=main.read_text()
start=old.index('        if other.a >= 1.0 {',old.index('impl Rgba {'))
end=old.index('\n    }\n}',start)
adapter="""        #[link(name="avblend")]
        unsafe extern "C" {fn av_blend(r:f32,g:f32,b:f32,a:f32,x:f32,y:f32,z:f32,t:f32,rr:*mut f32,gg:*mut f32,bb:*mut f32,aa:*mut f32);}
        let mut q = *self;
        unsafe {av_blend(self.r,self.g,self.b,self.a,other.r,other.g,other.b,other.a,&mut q.r,&mut q.g,&mut q.b,&mut q.a);}
        q"""
env=dict(os.environ)
for v in ['LD_LIBRARY_PATH','LIBRARY_PATH']:
 env[v]=str(n)+(':'+env[v] if env.get(v) else '')
def run(cmd,wd):
 a=sp.run(cmd,cwd=wd,capture_output=True,text=True,env=env)
 if a.returncode:print(a.stderr[-4200:],a.stdout[-1300:],file=__import__('sys').stderr);a.check_returncode()
 return a.stdout
so=n/'libavblend.so'
(n/'exports').write_text('{global: av_blend; local: *;};')
def one(mode,i):
 value='0.75' if i%2==0 else '0.25'
 t=time.monotonic()
 if mode=='inline':
  f.write_text(old[:start]+'        if other.r == -1.0 { return Rgba{r:'+value+',..*self} }\n'+old[start:])
 else:
  if mode=='and':
   (n/'blend.and').write_text((k/'blend.and').read_text().replace('0.25',value))
   run([env['ANDLANG'],'emit-c','blend.and','-o','blend.c'],n)
   run(['cc','-std=c11','-O0','-w','-fno-strict-aliasing','-fwrapv','-ffp-contract=off','-Dmain=unused_main','-fPIC','-ffunction-sections','-fdata-sections','-shared','-Wl,--gc-sections','-Wl,-z,defs','-Wl,--version-script=exports','blend.c','-lm','-o','tmp.so'],n)
  else:
   (n/'blend.rs').write_text((k/'blend.rs').read_text().replace('0.25',value))
   run(['rustc','--edition=2021','--crate-type','cdylib','blend.rs','-o','tmp.so'],n)
  os.replace(n/'tmp.so',so)
 t1=time.monotonic()
 log=run(['cargo','build','--locked','--offline','-j4','--message-format=json'],p)
 t2=time.monotonic()
 assert run([exe],p).strip()==value
 t3=time.monotonic()
 dirty=[x['target']['name'] for x in map(json.loads,log.splitlines()) if x['reason']=='compiler-artifact' and not x['fresh']]
 if i>=0 and mode!='inline':assert not dirty
 print(json.dumps(dict(mode=mode,step=i,ms=round(1000*(t3-t),2),provider_ms=round(1000*(t1-t),2),cargo_ms=round(1000*(t2-t1),2),run_ms=round(1000*(t3-t2),2),units=dirty,value=value,exe=hashlib.sha256(exe.read_bytes()).hexdigest(),lib_bytes=so.stat().st_size if mode!='inline' else 0)),flush=True)
def client_edits(mode,value):
 for i in range(3):
  t=time.monotonic()
  main.write_text((k/'client.rs').read_text().replace('fn main() {','fn main() { println!("edit'+str(i)+'");'))
  t1=time.monotonic()
  log=run(['cargo','build','--locked','--offline','-j4','--message-format=json'],p)
  t2=time.monotonic()
  assert run([exe],p).splitlines()==['edit'+str(i),value]
  t3=time.monotonic()
  dirty=[x['target']['name'] for x in map(json.loads,log.splitlines()) if x['reason']=='compiler-artifact' and not x['fresh']]
  assert dirty==['fixture']
  print(json.dumps(dict(mode=mode,step=i,ms=round(1000*(t3-t),2),provider_ms=0,cargo_ms=round(1000*(t2-t1),2),run_ms=round(1000*(t3-t2),2),units=dirty,value=value,exe=hashlib.sha256(exe.read_bytes()).hexdigest(),lib_bytes=0)),flush=True)
 main.write_text((k/'client.rs').read_text())

try:
 main.write_text((k/'client.rs').read_text())
 for i in range(-1,3):one('inline',i)
 client_edits('client_baseline','0.75')
 f.write_text(old[:start]+adapter+old[end:])
 one('and',-1)
 for i in range(6):
  for mode in (['and','rust'] if i%2==0 else ['rust','and']):one(mode,i)
 one('and',-3)
 client_edits('client_and','0.25')
finally:
 f.write_text(old);main.write_text(old_main)
END_ANDLANG_FILE
cat >kit/gp_fixture.toml <<'END_ANDLANG_FILE'
[package]
name="fixture"
version="0.1.0"
edition="2021"
[dependencies]
gpui={path="../gp/crates/gpui",features=["test-support"]}
END_ANDLANG_FILE
cat >kit/probe.and <<'END_ANDLANG_FILE'
fn main() { println("native only") }
END_ANDLANG_FILE

# gp_bridge.py reads ANDLANG from the environment and the Andlang provider
# path inside it invokes it, so this script owns the compiler location.
export ANDLANG="$PWD/a/andlang"

# The measurement conditions the original replay pins for this experiment.
# The compiler resolves its std and runtime directories relative to the
# working directory, and every invocation below runs from the experiment
# root, so the absolute paths under `a/` work everywhere.
unset CARGO_TARGET_DIR CARGO_BUILD_TARGET_DIR CARGO_BUILD_BUILD_DIR CARGO_BUILD_DIR CARGO_INCREMENTAL CARGO_PROFILE_DEV_DEBUG RUSTC_WRAPPER RUSTC_WORKSPACE_WRAPPER ANDLANG_CACHE_DIR PYTHONOPTIMIZE
export CARGO_BUILD_JOBS=4 CARGO_TERM_COLOR=never
# The std and runtime paths are resolved after the pinned compiler is
# downloaded, below: they do not exist yet. The pinned revision 37501b7e
# predates Gate 7, so discovery must find its stage0 layout; an inherited
# ANDLANG_STD_DIR or ANDLANG_RUNTIME_DIR must not leak into the run.

# Only the directories this experiment uses.
for x in a gp gtest colorlib; do [[ ! -e "$x" ]] || { echo "Use a fresh directory ($x exists)"; exit 1; }; done
get() { mkdir "$1"; curl -fsSL "https://codeload.github.com/$2/tar.gz/$3" | tar xz -C "$1" --strip-components=1; }

# The pinned compiler 37501b7e, built from its C seed as in the replay, then
# smoke-tested with the replay's probe program.
get a acoliver/andlang 37501b7e2b12ad9d1920ee8d87c29cbe82dd2764
. "$origin/compiler-layout.sh"
resolve_layout_checkout_bound "$PWD/a" gpui-smoke
export ANDLANG_STD_DIR ANDLANG_RUNTIME_DIR
(cd a; cc -std=c11 -O0 -fno-strict-aliasing -fwrapv -ffp-contract=off -w -o andlang0 bootstrap/andlang.c -lm; ./andlang0 build compiler -o andlang)
"$ANDLANG" build kit/probe.and -o native-only
./native-only

# The linked caller against GPUI c67328ab, the revision pinned by
# personal-agent 183601b, with test support as that pin uses it.
get gp zed-industries/zed c67328ab2e0d572718575e02ae07db37552e1cbe
mkdir -p gtest/src
echo 'fn main() {}' >gtest/src/main.rs
cp kit/gp_fixture.toml gtest/Cargo.toml
curl -fsSL "https://codeload.github.com/acoliver/personal-agent/tar.gz/183601b183847483dd0a43fddab02d0058f2d864" \
  | tar -xzO --strip-components=1 personal-agent-183601b183847483dd0a43fddab02d0058f2d864/Cargo.lock >gtest/Cargo.lock

(cd gtest && cargo tree -e normal,build -p gpui >/dev/null)
echo 'f79e0cb3b312c5972c062cadd93139238ba3ba2994d47d4dd7282446b0a276ce  gtest/Cargo.lock' | sha256sum -c -

# Resolve the full graph online, then run the experiment itself offline.
(cd gtest && cargo tree --locked -e normal,build >/dev/null)

(CARGO_PROFILE_DEV_DEBUG=0 CARGO_INCREMENTAL=0 python3 kit/gp_bridge.py | tee gp_bridge.jsonl)

# Medians per mode next to the JSONL, then the caller-hash guarantee.
python3 - <<'PY'
import json, statistics as st
from pathlib import Path
rows = list(map(json.loads, Path('gp_bridge.jsonl').read_text().splitlines()))
for mode in ['inline', 'client_baseline', 'and', 'rust', 'client_and']:
    b = [x for x in rows if x['mode'] == mode and x['step'] >= 0]
    if not b:
        continue
    ms = st.median(x['ms'] for x in b)
    print(f'{mode:15s} n={len(b)} median_ms={ms:.2f}')
# Fail if the caller executable hash changed across private provider edits.
shared = [x for x in rows if x['mode'] in ('and', 'rust') and x['step'] >= 0]
if not shared:
    raise SystemExit('no shared-provider rows in gp_bridge.jsonl')
hashes = {x['exe'] for x in shared}
if len(hashes) != 1:
    raise SystemExit(f'caller executable hash changed across private edits: {sorted(hashes)}')
print('caller executable hash stable across private provider edits:', hashes.pop())
PY
