#!/usr/bin/env bash
# test-steps.sh - the stamps of build.sh and its output folder, on its own lines from 'mkdir -p $W/st' to done_() in a made-up /w:
# a run with nothing to do keeps the finished zip, any step that runs empties the folder, another commit repeats every step.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; B="$HERE/build.sh"; FAILS=0; D="$(mktemp -d)"; trap 'rm -rf -- "$D"' EXIT
ok() { echo "  [PASS] $1"; }; bad() { echo "  [FAIL] $1"; sed 's/^/      /' "$D/out"; FAILS=$((FAILS + 1)); }
is() { local n="$1"; shift; if "$@"; then ok "$n"; else bad "$n"; fi; }
sed -n '/^mkdir -p \$W\/st /,/^done_() /p' "$B" > "$D/part"
is "the stamps' lines are found" [ "$(grep -c '^step() {\|^idx() \|^done_() \|^KEY=' "$D/part")" = 4 ]
# what every run does: each step in ORDER; the package step leaves a zip, $FAIL stops before its step ends
cat > "$D/run" <<'E'
set -euo pipefail
W="$D/w"; OUT="$W/out"; for v in $(grep -o '\$[A-Z_0-9]*' <<<"$(grep '^KEY=' "$D/part")" | tr -d '$' | sort -u); do declare "$v=x"; done
OURS_COMMIT="$1"; . "$D/part"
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
# the package step names what it was built from and lists that file
is "the package names its commits" [ "$(sed -n '/^if step package/,$p' "$B" | grep -c 'packaging \$UW_COMMIT.*ungoogled-chromium \$U_COMMIT.*patches \$OURS_COMMIT.*symbols \$SYMBOLS\|sha256sum -- .* versions.txt > SHA256SUMS')" = 2 ]
is "nothing goes into the output folder before the package step" [ -z "$(sed -n '/^done_() /,/^if step package/p' "$B" | grep '\$OUT')" ]
echo "$FAILS failure(s)"; [ "$FAILS" -eq 0 ]
