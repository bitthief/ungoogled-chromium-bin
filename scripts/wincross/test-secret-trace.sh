#!/usr/bin/env bash
# test-secret-trace.sh - build.sh runs under set -x, so a secret read with the trace on lands in the build log.
# Checks: (1) the block between '# secret-read: begin' and '# secret-read: end', run under set -euxo pipefail with a
# seeded sccache.env, prints the seeded value nowhere; (2) no line outside that block reads /dev/shm (source, ., cat,
# <) or names a *PASSWORD*/*TOKEN*/*SECRET* variable; (3) the build does not print its environment (env, set,
# printenv, declare -p, export -p).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; B="$HERE/build.sh"; FAILS=0
ok() { echo "  [PASS] $1"; }; bad() { echo "  [FAIL] $1"; FAILS=$((FAILS + 1)); }
T="$(mktemp -d)"; trap 'rm -rf -- "$T"' EXIT

block="$(sed -n '/# secret-read: begin/,/# secret-read: end/p' "$B")"
[ "$(grep -c '# secret-read: begin' "$B")" = 1 ] && [ -n "$block" ] && ok "one secret-read block" || bad "one secret-read block"
printf 'SCCACHE_WEBDAV_PASSWORD=SEEDED-9f3a\nSCCACHE_WEBDAV_USERNAME=user\n' > "$T/sccache.env"
run="${block//\/dev\/shm\/sccache.env/$T/sccache.env}"
bash -c "set -euxo pipefail; $run"$'\n'"{ set +x; } 2>/dev/null; test \"\$SCCACHE_WEBDAV_PASSWORD\" = SEEDED-9f3a" > "$T/out" 2>&1; rc=$?
[ "$rc" = 0 ] && ok "the block reads the env" || bad "the block reads the env (rc $rc)"
grep -q SEEDED-9f3a "$T/out" && bad "the seeded value reached the trace" || ok "the seeded value is not in the trace"

outside="$(sed '/# secret-read: begin/,/# secret-read: end/d' "$B" | grep -v '^\s*#')"
shm="$(grep -nE '/dev/shm' <<< "$outside" | grep -vE '\[ (! )?-f /dev/shm/sccache\.env \]')"
if [ -n "$shm" ]; then
    bad "/dev/shm is read outside the block: $(head -n 2 <<< "$shm")"
else ok "/dev/shm only tested for, never read, outside the block"; fi
if grep -qE '\$\{?[A-Z_]*(PASSWORD|TOKEN|SECRET)' <<< "$outside"; then bad "a secret variable is expanded outside the block"; else ok "no secret variable expanded outside the block"; fi
if grep -qE '(^|[;&|[:space:]])(env|printenv|declare -p|export -p|set)[[:space:]]*($|[;&|>])' <<< "$outside"; then bad "the build prints its environment"; else ok "the build never prints its environment"; fi

echo "$FAILS failure(s)"; [ "$FAILS" -eq 0 ]
