#!/usr/bin/env bash
# test-steps.sh - the stamps of build.sh and its output folder, on its own lines from 'mkdir -p $W/st' to done_() in a made-up /w:
# a run with nothing to do keeps the finished zip, any step that runs empties the folder, another commit repeats every step.
# Then the cache's lines on stubs: whose statistics are shipped. Lines that reach further than meant, or the real /w, are refused unrun.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; B="$HERE/build.sh"; FAILS=0
D="$(mktemp -d)"; [[ $D =~ ^/[A-Za-z0-9._/-]+$ ]] || { echo "REFUSED: no temp folder with a plain path ('$D'); nothing was run" >&2; exit 2; }
trap 'rm -rf -- "$D"' EXIT; : > "$D/out"
ok() { echo "  [PASS] $1"; }; bad() { echo "  [FAIL] $1"; sed 's/^/      /' "$D/out"; FAILS=$((FAILS + 1)); }
is() { local n="$1"; shift; if "$@"; then ok "$n"; else bad "$n"; fi; }
# the lines taken from a build.sh: the stamps', and from the cache's to the ninja step with smoke_ok and the package step's statistics
part() { sed -n '/^mkdir -p \$W\/st /,/^done_() /p' "$1"; }
cache() {
  sed -n '/^smoke_ok() {/,/^}/p' "$1"; sed -n '/^WRAP=""$/,/^if step ninja;/p' "$1" | sed "s#/dev/shm/sccache.env#$D/sccache.env#g"
  sed -n '/^if step package; then$/,/sccache\.stats/p' "$1"; echo 'done_ package; fi'
}
# may lines run? A respelled first or last line makes sed take all to the file's end: as root on the build server that is the recipe
# itself. So: the steps they hold, in order, are the ones named, the lines named are there once each, no folder is set and no
# real /w or /dev/shm is named. It only reads; a count that cannot be made is a no
sound() {   # file, its steps, then the starts of lines it must hold once
  local t l; t="$(grep -v '^[[:space:]]*#' "$1")"; t="${t//"$D"/@}"
  [ "$(grep -oE '(^|[^A-Za-z0-9_])step [a-z]+; then' <<< "$t" | sed 's/.*step //; s/;.*//' | tr '\n' ' ')" = "$2" ] || { echo "its steps are not '$2'"; return 1; }
  shift 2; for l in "$@"; do [ "$(grep -cF -- "@@$l" <<< "@@${t//$'\n'/$'\n'@@}")" = 1 ] || { echo "not one line that starts with '$l'"; return 1; }; done
  [ "$(grep -cE '(^|[^A-Za-z0-9_])(W|S|U|UW|IN|OUT)\+?=' <<< "$t")" = 0 ] || { echo "a folder is set"; return 1; }
  [ "$(grep -cE '(^|[^@A-Za-z0-9_])/w([^A-Za-z0-9_-]|$)|/dev/+shm' <<< "$t")" = 0 ] || { echo "a real /w or /dev/shm is named"; return 1; }
}
sound1() { sound "$1" "" 'mkdir -p $W/st ' 'KEY=' 'idx() ' 'step() {' 'done_() '; }
sound2() { sound "$1" "gn smoke ninja package " 'smoke_ok() {' 'WRAP=""' 'cd $S' 'if step ninja;' 'if step package;' '  [ -n "$WRAP" ] && sccache --show-stats > $OUT/sccache.stats'; }
part "$B" > "$D/part"; cache "$B" > "$D/cache"
why="$(sound1 "$D/part")" && why="$(sound2 "$D/cache")" || { echo "REFUSED: the lines taken from build.sh are not the ones this test is for: $why. Nothing of it was run" >&2; exit 2; }
# build.sh respelled, as data: the lines are only read, never run
while IFS='|' read -r n e; do
  sed "$e" "$B" > "$D/respelled"; part "$D/respelled" > "$D/p1"; cache "$D/respelled" > "$D/p2"
  if cmp -s "$D/respelled" "$B" || { sound1 "$D/p1" && sound2 "$D/p2"; } > /dev/null; then bad "refused: $n"; else ok "refused: $n"; fi
done <<'E'
the stamps' last line respelled|s#^done_() {#function done_ {#
the stamps' first line respelled|s#^mkdir -p $W/st #mkdir -p "$W/st" #
W set among the stamps|s#^ORDER=#W=/w; &#
the output folder by its full path|s#rm -rf -- "$OUT"#rm -rf -- /w/out#
the output folder with /w/out as its default|s#rm -rf -- "$OUT"#rm -rf -- "${OUT:-/w/out}"#
the ninja step respelled|s#^if step ninja;#if  step ninja;#
the statistics' line respelled|s#> $OUT/sccache.stats#> "$OUT/sccache.stats"#
the credentials' path respelled|s#/dev/shm/#/dev//shm/#g
E
# what every run does: each step in ORDER; the package step leaves a zip, $FAIL stops before its step ends
cat > "$D/run" <<'E'
set -euo pipefail
for v in $(grep -o '\$[A-Z_0-9]*' <<<"$(grep '^KEY=' "$D/part")" | tr -d '$' | sort -u); do declare "$v=x"; done
W="$D/${IN_W:-w}"; OUT="$W/out"; S="$W/src"; U="$W/u"; UW="$W/uw"
OURS_COMMIT="$1"; . "$D/part"
# with IN_W: the cache's lines alone, in a /w of their own
if [ -n "${IN_W:-}" ]; then [ -z "${DROP:-}" ] || rm -f "$W/st/$DROP.done"; . "$D/cache"; exit 0; fi
[ -z "${DROP:-}" ] || rm -f "$W/st/$DROP.done"
for s in $ORDER; do if step "$s"; then echo "$s" >> "$D/log"; [ "$s" != "${FAIL:-}" ] || exit 3; [ "$s" != package ] || echo "$1" > "$OUT/x.zip"; done_ "$s"; fi; done
E
export D
run() { : > "$D/log"; bash "$D/run" "$1" > "$D/out" 2>&1; rc=$?; }
zip_() { [ "$(cat "$D/w/out/x.zip" 2>/dev/null)" = "$1" ]; }; none() { [ -z "$(ls -A "$D/w/out")" ]; }; did() { [ "$(tr '\n' ' ' < "$D/log")" = "$1" ]; }
run a; is "a first run makes the zip" zip_ a; all="$(tr '\n' ' ' < "$D/log")"
run a; is "a rerun runs no step" did ""; is "  and keeps the zip" zip_ a
DROP=ninja run a; is "one step again repeats what follows" did "ninja package "; is "  and makes the zip anew" zip_ a
DROP=ninja FAIL=ninja run a; is "a step that fails leaves no earlier zip" none; is "  and stops" [ "$rc" = 3 ]
run a; FAIL=pkgs run b; is "another commit whose first step fails leaves no earlier zip" none
run b; is "another commit repeats every step" did "$all"; is "  and its zip is there" zip_ b
rm "$D/w/st/KEY"; run b; is "stamps without a KEY: every step again" did "$all"
# the cache's lines on stubs: statistics are shipped only for a build that used the cache
mkdir "$D/bin"; printf 'SCCACHE_WEBDAV_%s=x\n' ENDPOINT USERNAME PASSWORD > "$D/sccache.env"
G="$HERE/testdata/sccache-webdav.stats"; sed -E 's/^(Cache write errors +)0/\13/' "$G" > "$D/bad.stats"
printf '#!/bin/sh\nexit 0\n' > "$D/bin/ninja"; printf '#!/bin/sh\n[ "$1" != --show-stats ] || cat "$D/stats"\n' > "$D/bin/sccache"; chmod +x "$D"/bin/*
build() {   # its /w, the statistics sccache shows
  local s="$D/$1/src"; cp "$2" "$D/stats"
  if [ ! -d "$s" ]; then
    mkdir -p "$s/tools/gn/bootstrap" "$s/out/Default" "$D/$1/u" "$D/$1/uw"; echo is_debug=false | tee "$D/$1/u/flags.gn" > "$D/$1/uw/flags.windows.gn"
    printf '#!/bin/sh\nexit 0\n' | tee "$s/out/Default/gn" > "$s/tools/gn/bootstrap/bootstrap.py"; chmod +x "$s/out/Default/gn" "$s/tools/gn/bootstrap/bootstrap.py"
  fi
  PATH="$D/bin:$PATH" IN_W="$1" bash "$D/run" a > "$D/out" 2>&1; rc=$?
}
said() { grep -qx "$1" "$D/out"; }; stats() { [ "$rc" = 0 ] && [ -s "$D/$1/out/sccache.stats" ]; }
plain() { [ "$rc" = 0 ] && [ -f "$D/$1/st/package.done" ] && [ ! -e "$D/$1/out/sccache.stats" ] && ! grep -q '^cc_wrapper=\|^use_clang_modules=' "$D/$1/src/out/Default/args.gn"; }
build kept "$G"; is "a cache that works is kept" said SCCACHE-OK; is "  and its statistics are shipped" stats kept
build dropped "$D/bad.stats"; is "a cache with write errors is dropped" said SCCACHE-DROPPED; is "  and leaves no statistics and no argument" plain dropped
DROP=package build dropped "$G"; is "  nor does a rerun that packages again" plain dropped
DROP=gn build dropped "$G"; is "  nor one that starts before the cache's check" plain dropped
# a command that fails inside a step stops the run and leaves no stamp: the packages' step and the end of the package step, whole,
# on stubs (apt-get by its bare name alone, so that the stub is what runs)
ends() { sed -n '/^if step pkgs; then$/,/ done_ pkgs; fi$/p; /^if step package; then$/p; /^  cd \$OUT/,/ done_ package; fi$/p' "$1"; }
sound3() {
  sound "$1" "pkgs package " '  apt-get update -q' '  cd $OUT' '  done_ pkgs; fi' '  done_ package; fi' || return 1
  [ "$(grep -v '^ *#' "$1" | grep -cE '[^[:space:]]apt-get|command |sudo ')" = 0 ] || { echo "apt-get is not called by its bare name"; return 1; }
}
ends "$B" > "$D/ends"; why="$(sound3 "$D/ends")" || { echo "REFUSED: the ends of build.sh's steps are not the ones this test is for: $why. They were not run" >&2; exit 2; }
sed 's#apt-get #/usr/bin/apt-get #' "$D/ends" > "$D/p1"; if sound3 "$D/p1" > /dev/null; then bad "refused: apt-get by its path"; else ok "refused: apt-get by its path"; fi
printf '#!/bin/sh\necho "$1" >> "$D/log"\n[ "$1" != update ] || [ ! -e "$D/locked" ] || exit 100\n' > "$D/bin/apt-get"
printf '#!/bin/sh\n[ ! -e "$D/full" ] || { echo cut; exit 1; }\nexec /usr/bin/sha256sum "$@"\n' > "$D/bin/sha256sum"; chmod +x "$D"/bin/*
cat > "$D/run3" <<'E'
set -euo pipefail
W="$D/e"; OUT="$W/out"; mkdir -p "$W/st" "$OUT"
done_() { echo 1 > "$W/st/$1.done"; }
step() { [ ! -f "$W/st/$1.done" ] || return 1; rm -rf -- "$OUT"; mkdir -p "$OUT"; [ "$1" != package ] || touch "$OUT/x.zip" "$OUT/args.gn" "$OUT/versions.txt"; }
. "$D/ends"
E
last() { : > "$D/log"; PATH="$D/bin:$PATH" bash "$D/run3" > "$D/out" 2>&1; rc=$?; }
touch "$D/locked"; last; is "a package list that is not updated stops the run" [ "$rc" = 100 ]; is "  installs nothing and leaves no stamp" [ "$(cat "$D/log") $(ls "$D/e/st")" = "update " ]
rm "$D/locked"; last; is "  so the next run installs" [ "$rc $(tr '\n' ' ' < "$D/log")" = "0 update install " ]
is "SHA256SUMS lists the files" [ "$(wc -l < "$D/e/out/SHA256SUMS")" = 3 ]
rm "$D/e/st/package.done"; touch "$D/full"; last; is "a sha256sum that fails stops the run" [ "$rc" != 0 ]; is "  and leaves no stamp" [ ! -e "$D/e/st/package.done" ]
rm "$D/full"; last; is "  so the next run lists them all" [ "$rc $(wc -l < "$D/e/out/SHA256SUMS")" = "0 3" ]
# nor may one hide before an && (set -e goes on and the step is stamped): only a test, an if or a ( ) may stand there
for b in "$B" "$HERE/../linux-server/build.sh"; do
  hidden="$(grep -nE '(^ *|; *)(apt-get|cd|chattr|cp|curl|ln|mkdir|printf|rm|rsync|sha256sum|shopt|tar|unzip)( [^;|]*)? && ' "$b" | cut -d: -f1 | tr '\n' ' ')"
  is "no command before an && in ${b#"$HERE/"}${hidden:+, lines $hidden}" [ -s "$b" -a -z "$hidden" ]
done
# the package step names what it was built from and lists that file
is "the package names its commits" [ "$(sed -n '/^if step package/,$p' "$B" | grep -c 'packaging \$UW_COMMIT.*ungoogled-chromium \$U_COMMIT.*patches \$OURS_COMMIT.*symbols \$SYMBOLS\|sha256sum -- .* versions.txt > SHA256SUMS')" = 2 ]
is "nothing goes into the output folder before the package step" [ -z "$(sed -n '/^done_() /,/^if step package/p' "$B" | grep '\$OUT')" ]
echo "$FAILS failure(s)"; [ "$FAILS" -eq 0 ]
