#!/bin/bash
# compile.sh - the compile half of build.sh, run by it inside upstream's build container over a prepared tree: the
# compiler cache if there is one, the objects our patches touch, then Chromium. The same commands as upstream's CI
# script, without its time limit.
# shellcheck disable=SC2154  # setup_paths sets _src_dir and _build_dir
set -euxo pipefail
. /repo/scripts/shared.sh
setup_paths
cd "$_src_dir"
A=out/Default/args.gn
# as upstream's CI: nightly features with the stable Rust compiler, and librustc_driver found beside it
export RUSTC_BOOTSTRAP=1
export RUSTFLAGS="${RUSTFLAGS:-} -Clink-args=-Wl,-z,origin -Clink-args=-Wl,-rpath,\$ORIGIN/../lib"
{ rustc --version; cargo --version; third_party/llvm-build/Release+Asserts/bin/clang --version | head -n 1
  third_party/rust-toolchain/bin/rustc --version || true
  echo "crubit $(git -C crubit rev-parse HEAD)"; echo "node $(node --version)"; echo "tsc $(tsc --version)"; } > "$_build_dir/versions.txt"

# sccache's --show-stats after the smoke build: the WebDAV cache, written without errors or read for every
# call (a rerun finds everything there), and nearly every call cacheable; a line that is missing fails it. Kept the same as ../wincross/build.sh's (test-compile.sh)
smoke_ok() {
  grep -qiE '^Cache location[[:space:]]+webdav,' "$1" &&
  awk '/^Compilations /{c=$2} /^Cache write errors/{e=$4; se=1} /^Non-cacheable calls/{n=$3; sn=1} /^Average cache write/{a=$4} /^Cache hits +[0-9]/{h=$3} END{exit !(c+h>0 && se && e==0 && (c==0 || a>0) && sn && n<(c+h)/10)}' "$1"
}

WRAP=""
if [ -f /dev/shm/sccache.env ] && [ ! -f "$_build_dir/sccache-off" ]; then
  # the trace off while the credentials are read; kept the same as ../wincross/build.sh's block (test-compile.sh)
  # secret-read: begin
  # the file is parsed, never sourced (nothing in it runs, no error echoes a line); only the SCCACHE_WEBDAV_* names are
  # taken, and they reach the sccache server alone: exported only inside the subshell that execs it, so ninja and the
  # compilers never see them
  { set +x; } 2>/dev/null
  # a CRLF line end and an 'export ' prefix are taken; ENDPOINT, USERNAME and PASSWORD must all be there (a missing
  # one is named, never a value), else the build goes on without sccache. The values reach sccache through the
  # environment of a subshell that execs it - never a command line (/proc/<pid>/cmdline is readable by every user)
  ccenv=(); have=" "
  while IFS= read -r l || [ -n "$l" ]; do
    l=${l%$'\r'}; l=${l#export }
    [[ $l =~ ^(SCCACHE_WEBDAV_(ENDPOINT|USERNAME|PASSWORD|KEY_PREFIX))=(.*)$ ]] || continue
    n=${BASH_REMATCH[1]}; k=${BASH_REMATCH[2]}; v=${BASH_REMATCH[3]}
    if [[ $v =~ ^\"(.*)\"$ || $v =~ ^\'(.*)\'$ ]]; then v=${BASH_REMATCH[1]}; fi
    ccenv+=("$n=$v"); have+="$k "
  done < /dev/shm/sccache.env 2>/dev/null
  missing=""; for k in ENDPOINT USERNAME PASSWORD; do [[ $have == *" $k "* ]] || missing+=" SCCACHE_WEBDAV_$k"; done
  if [ -z "$missing" ]; then
    ( export SCCACHE_IDLE_TIMEOUT=0 SCCACHE_DIRECT=false "${ccenv[@]}"; exec sccache --start-server ) >/dev/null 2>&1 || true
  fi
  [ -z "$missing" ] || echo "sccache.env lacks$missing - the build goes on without sccache"
  # BASH_REMATCH would keep the last value matched: match a name over it
  [[ ${k:-none} =~ ^[A-Z_a-z]+$ ]] || true; ccenv=(); unset l n k v; set -x
  # secret-read: end
  if [ -z "$missing" ]; then export SCCACHE_IDLE_TIMEOUT=0 SCCACHE_DIRECT=false; WRAP=sccache; fi
fi
# the two cache lines are written anew on every run; without the cache args.gn is upstream's with our groups' arguments
set_args() {
  sed -i -e '/^cc_wrapper=/d' -e '/^use_clang_modules=/d' "$A"
  # sccache cannot cache a Clang-modules compile
  [ -z "$WRAP" ] || printf '%s\n' 'use_clang_modules=false' 'cc_wrapper="sccache"' >> "$A"
  ./out/Default/gn gen out/Default --fail-on-unused-args
}
set_args
if [ -n "$WRAP" ] && [ ! -f "$_build_dir/smoke.done" ]; then
  # base must be written to the cache without errors, or read from it whole, else the build goes on without it
  if timeout 1800 ninja -C out/Default base && sccache --show-stats > "$_build_dir/smoke.stats" 2>&1 && smoke_ok "$_build_dir/smoke.stats"; then
    echo SCCACHE-OK; touch "$_build_dir/smoke.done"
  else
    echo SCCACHE-DROPPED; cat "$_build_dir/smoke.stats" || true
    touch "$_build_dir/sccache-off"; WRAP=""; set_args
  fi
fi
# a compile error in one of our patches shows here, before the long part
python3 /repo/_ours/scripts/early_objects.py --timeout 3000 --patches /repo/patches/ungoogled-chromium-bin -- ninja -C out/Default
time ninja -C out/Default chrome chromedriver
# one test a line: set -e does not stop at a test that fails before an &&
[ -x out/Default/chrome ]
[ -x out/Default/chromedriver ]
[ -z "$WRAP" ] || sccache --show-stats > "$_build_dir/sccache.stats" 2>&1 || true
echo COMPILE-DONE
