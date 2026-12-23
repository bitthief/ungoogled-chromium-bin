#!/usr/bin/env bash
# test-smoke-stats.sh [script] - smoke_ok of build.sh (or of the script named) on sccache --show-stats outputs: a real WebDAV run's (testdata/, the name
# redacted) passes; the local disk, write errors, nothing compiled and mostly non-cacheable calls fail.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; FAILS=0; B="${1:-$HERE/build.sh}"
ok() { echo "  [PASS] $1"; }; bad() { echo "  [FAIL] $1"; FAILS=$((FAILS + 1)); }
T="$(mktemp -d)"; trap 'rm -rf -- "$T"' EXIT
eval "$(sed -n '/^smoke_ok() {/,/^}/p' "$B")"
declare -F smoke_ok >/dev/null && ok "smoke_ok is defined in build.sh" || { bad "smoke_ok is defined in build.sh"; echo "$FAILS failure(s)"; exit 1; }
R="$HERE/testdata/sccache-webdav.stats"
smoke_ok "$R" && ok "a real WebDAV run passes" || bad "a real WebDAV run passes"
case_() { sed -E "$2" "$R" > "$T/s"; if smoke_ok "$T/s"; then bad "$1 fails"; else ok "$1 fails"; fi; }
case_ "the local disk cache" 's#^Cache location .*#Cache location                  Local disk: "/root/.cache/sccache"#'
case_ "a cache write error" 's/^(Cache write errors +)0/\13/'
case_ "nothing compiled" 's/^(Compilations +)[0-9]+/\10/'
case_ "mostly non-cacheable calls" 's/^(Non-cacheable calls +)0/\140000/'
case_ "no line of cache write errors" '/^Cache write errors/d'
case_ "no line of non-cacheable calls" '/^Non-cacheable calls/d'
case_ "no cache write time" 's/^(Average cache write +)[0-9.]+/\10.000/'
echo "$FAILS failure(s)"; [ "$FAILS" -eq 0 ]
