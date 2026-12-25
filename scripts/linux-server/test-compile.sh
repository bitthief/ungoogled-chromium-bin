#!/usr/bin/env bash
# test-compile.sh - compile.sh keeps wincross/build.sh's secret-read block and smoke check word for word and passes their
# tests; build.sh never reads the credentials; compile.sh's order and arguments on stubs, with and without the cache.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; WC="$HERE/../wincross"; FAILS=0
ok() { echo "  [PASS] $1"; }; bad() { echo "  [FAIL] $1"; FAILS=$((FAILS + 1)); }
T="$(mktemp -d)" && [ -d "$T" ] || { echo "REFUSED: no temp folder; nothing was run" >&2; exit 2; }
trap 'rm -rf -- "$T"' EXIT
part() { sed -n "/$1/,/$2/p" "$3"; }
for p in '# secret-read: begin|# secret-read: end' '^smoke_ok() {|^}'; do
  a="$(part "${p%%|*}" "${p##*|}" "$WC/build.sh")"; b="$(part "${p%%|*}" "${p##*|}" "$HERE/compile.sh")"
  [ -n "$a" ] && [ "$a" = "$b" ] && ok "the same in both recipes: ${p%%|*}" || bad "the same in both recipes: ${p%%|*}"
done
for t in test-secret-trace.sh test-smoke-stats.sh; do
  bash "$WC/$t" "$HERE/compile.sh" > "$T/o" 2>&1 && ok "$t on compile.sh" || { bad "$t on compile.sh"; grep FAIL "$T/o"; }
done
# build.sh may ask who owns the credentials' file and hand it to the container, no more: these two lines name it, whole
cat > "$T/two" <<'E'
if [ -f /dev/shm/sccache.env ]; then f=$(stat -c '%u:%g %a' /dev/shm/sccache.env); [ "$f" = "1000:1000 600" ] || { echo "/dev/shm/sccache.env is $f, not 1000:1000 600" >&2; exit 2; }; fi
cc=(); [ ! -f /dev/shm/sccache.env ] || cc=(-v /dev/shm/sccache.env:/dev/shm/sccache.env:ro -v "$W/dl/sccache:/usr/local/bin/sccache:ro")
E
grep -v '^ *#' "$HERE/build.sh" | grep '/dev/shm' | cmp -s - "$T/two" && ok "build.sh only checks the credentials' file and hands it to the container" || bad "build.sh only checks the credentials' file and hands it to the container"

# compile.sh on a stub tree: /repo and /dev/shm/sccache.env rewritten to the test's folder
run_() {   # name, 'cache' or '', the smoke stats file, a program ninja does not leave
  local d="$T/$1" s; mkdir -p "$d/repo/scripts" "$d/bin" "$d/repo/build/src/out/Default" "$d/repo/build/src/third_party/llvm-build/Release+Asserts/bin" "$d/repo/build/src/crubit"
  printf 'setup_paths() { _build_dir=%s/repo/build; _src_dir=$_build_dir/src; }\n' "$d" > "$d/repo/scripts/shared.sh"
  printf 'is_debug=false\nuse_sysroot=true\n' > "$d/repo/build/src/out/Default/args.gn"
  for s in rustc cargo node tsc git python3 ninja; do printf '#!/bin/sh\necho "%s $*" >> %s/log\n' "$s" "$d" > "$d/bin/$s"; done
  printf '#!/bin/sh\necho "sccache $*" >> %s/log\n[ "$1" = --show-stats ] && cat %s\nexit 0\n' "$d" "$3" > "$d/bin/sccache"
  printf '#!/bin/sh\necho "gn: $(tr "\\n" " " < out/Default/args.gn)" >> %s/log\n' "$d" > "$d/repo/build/src/out/Default/gn"
  for s in chrome chromedriver; do printf '#!/bin/sh\n' > "$d/repo/build/src/out/Default/$s"; done
  cp "$d/bin/rustc" "$d/repo/build/src/third_party/llvm-build/Release+Asserts/bin/clang"
  chmod +x "$d"/bin/* "$d"/repo/build/src/out/Default/{gn,chrome,chromedriver} "$d/repo/build/src/third_party/llvm-build/Release+Asserts/bin/clang"
  [ -z "${4:-}" ] || printf 'rm -f out/Default/%s\n' "$4" >> "$d/bin/ninja"
  [ -z "$2" ] || printf 'SCCACHE_WEBDAV_%s=x\n' ENDPOINT USERNAME PASSWORD > "$d/sccache.env"
  sed -e "s#/repo/#$d/repo/#g" -e "s#/dev/shm/sccache.env#$d/sccache.env#g" "$HERE/compile.sh" > "$d/compile.sh"
  PATH="$d/bin:$PATH" bash "$d/compile.sh" > "$d/out" 2>&1
}
G="$WC/testdata/sccache-webdav.stats"; sed -E 's/^(Cache write errors +)0/\13/' "$G" > "$T/bad.stats"
order() { grep -E '^(ninja|gn:|python3|sccache --start)' "$T/$1/log" | sed -E "s#$T/$1/##g; s/^python3 .*/early/; s/^gn: .*cc_wrapper.*/gn cache/; s/^gn: .*/gn plain/; s/^ninja -C out.Default //; s/^sccache .*/server/" | tr '\n' ',' ; }
run_ plain '' "$G"; [ "$(order plain)" = 'gn plain,early,chrome chromedriver,' ] && grep -qx COMPILE-DONE "$T/plain/out" && ok "without credentials: no cache" || bad "without credentials: no cache ($(order plain))"
run_ cache cache "$G"; [ "$(order cache)" = 'server,gn cache,base,early,chrome chromedriver,' ] && [ -s "$T/cache/repo/build/sccache.stats" ] && ok "with a cache that works: kept" || bad "with a cache that works: kept ($(order cache))"
run_ drop cache "$T/bad.stats"; [ "$(order drop)" = 'server,gn cache,base,gn plain,early,chrome chromedriver,' ] && grep -qx SCCACHE-DROPPED "$T/drop/out" && ok "with write errors: dropped, both arguments gone" || bad "with write errors: dropped ($(order drop))"
cmp -s "$T/drop/repo/build/src/out/Default/args.gn" "$T/plain/repo/build/src/out/Default/args.gn" && ok "a dropped cache leaves upstream's arguments" || bad "a dropped cache leaves upstream's arguments"
grep -q 'gn: .*use_clang_modules=false cc_wrapper="sccache"' "$T/cache/log" && ok "the cache writes both arguments" || bad "the cache writes both arguments"
# a missing program stops the script: the ninja stub removes it
for m in chrome chromedriver; do
  run_ "no-$m" '' "$G" "$m"; r=$?
  [ "$r" != 0 ] && ! grep -qx COMPILE-DONE "$T/no-$m/out" && ok "without $m: stops" || bad "without $m: stops (rc $r)"
done
# no test goes on without its temp folder (as root on a server with a full /tmp its files would land in /). Only the line that
# makes the folder is run, never the test
for t in "$HERE"/test-*.sh "$WC"/test-*.sh; do
  l="$(grep '^[A-Z]="$(mktemp -d)"' "$t")"
  [ "$(grep -c . <<< "$l")" = 1 ] && [[ "$(bash -c "mktemp() { return 1; }; $l"$'\n'"echo WENT-ON" 2>&1)" == REFUSED:* ]] && ok "${t##*/} stops without a temp folder" || bad "${t##*/} stops without a temp folder"
done
# the Windows recipe's drop leaves neither argument
grep -F 'echo SCCACHE-DROPPED' "$WC/build.sh" | grep -F "'/^cc_wrapper=/d'" | grep -qF "'/^use_clang_modules=/d'" && ok "the Windows recipe's drop takes both arguments out" || bad "the Windows recipe's drop takes both arguments out"
echo "$FAILS failure(s)"; [ "$FAILS" -eq 0 ]
