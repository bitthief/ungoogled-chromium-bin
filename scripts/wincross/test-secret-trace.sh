#!/usr/bin/env bash
# test-secret-trace.sh [script] - build.sh (or the script named) runs under set -x, so a secret read with the trace on lands in the build log.
# Checks: (1) the block between '# secret-read: begin' and '# secret-read: end', run under set -euxo pipefail with a
# seeded sccache.env, prints the seeded value nowhere, hands the credentials to the sccache server only and runs
# nothing from the file; (2) no line outside that block reads /dev/shm (source, ., cat,
# <) or names a *PASSWORD*/*TOKEN*/*SECRET* variable; (3) the build does not print its environment (env, set,
# printenv, declare -p, export -p).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; B="${1:-$HERE/build.sh}"; FAILS=0
ok() { echo "  [PASS] $1"; }; bad() { echo "  [FAIL] $1"; FAILS=$((FAILS + 1)); }
T="$(mktemp -d)" && [ -d "$T" ] || { echo "REFUSED: no temp folder; nothing was run" >&2; exit 2; }
trap 'rm -rf -- "$T"' EXIT

block="$(sed -n '/# secret-read: begin/,/# secret-read: end/p' "$B")"
[ "$(grep -c '# secret-read: begin' "$B")" = 1 ] && [ -n "$block" ] && ok "one secret-read block" || bad "one secret-read block"
# a stub sccache records the environment it was started with; a line that would run code if sourced must not run
# stubs of sccache and env record their command lines: a credential must reach sccache in its environment, never an argv
mkdir -p "$T/bin"; printf '#!/bin/sh\necho "sccache $*" >> "%s/argv.log"\nenv > "%s/sccache.env.seen"\n' "$T" "$T" > "$T/bin/sccache"
printf '#!/bin/sh\necho "env $*" >> "%s/argv.log"\nexec %s "$@"\n' "$T" "$(command -v env)" > "$T/bin/env"; chmod +x "$T/bin/sccache" "$T/bin/env"
# CRLF line ends and an 'export ' prefix are taken (a Windows-edited file)
# (the quoted password last, so the block's last match is it: BASH_REMATCH must not keep it)
printf 'SCCACHE_WEBDAV_ENDPOINT=https://cache.example/\r\nSCCACHE_WEBDAV_USERNAME=user\r\nOTHER=x\nSCCACHE_WEBDAV_KEY_PREFIX=$(touch %s/ran)\nexport SCCACHE_WEBDAV_PASSWORD="SEEDED-9f3a"\r\n' "$T" > "$T/sccache.env"
run="${block//\/dev\/shm\/sccache.env/$T/sccache.env}"
PATH="$T/bin:$PATH" bash -c "set -euxo pipefail; $run"$'\n'"{ set +x; } 2>/dev/null; declare -p > \"$T/after.env\"" > "$T/out" 2>&1; rc=$?
[ "$rc" = 0 ] && ok "the block runs under set -euxo pipefail" || bad "the block runs under set -euxo pipefail (rc $rc)"
grep -qx 'SCCACHE_WEBDAV_PASSWORD=SEEDED-9f3a' "$T/sccache.env.seen" 2>/dev/null && grep -qx 'SCCACHE_WEBDAV_USERNAME=user' "$T/sccache.env.seen" \
  && ok "the sccache server is started with the credentials" || bad "the sccache server is started with the credentials"
grep -q '^OTHER=' "$T/sccache.env.seen" 2>/dev/null && bad "a name other than SCCACHE_WEBDAV_* is taken" || ok "only SCCACHE_WEBDAV_* names are taken"
[ -e "$T/ran" ] && bad "the env file's text ran as code" || ok "the env file is parsed, never run"
grep -qE 'SEEDED-9f3a|^declare -[a-z]*x[a-z]* SCCACHE_WEBDAV_' "$T/after.env" && bad "a credential is left in the build's variables (declare -p) or BASH_REMATCH" || ok "no credential is left in the build's variables (declare -p) or BASH_REMATCH"
grep -q 'sccache' "$T/argv.log" 2>/dev/null && ! grep -q 'SEEDED-9f3a' "$T/argv.log" && ok "the credentials never go on a command line" || bad "the credentials never go on a command line"
# a file without the password: no server, the missing name said, no value
rm -f "$T/sccache.env.seen"; printf 'SCCACHE_WEBDAV_ENDPOINT=https://cache.example/\nSCCACHE_WEBDAV_USERNAME=SEEDED-user\n' > "$T/sccache.env"
PATH="$T/bin:$PATH" bash -c "set -euxo pipefail; $run" > "$T/out2" 2>&1
[ ! -e "$T/sccache.env.seen" ] && grep -q 'lacks SCCACHE_WEBDAV_PASSWORD' "$T/out2" && ! grep -q SEEDED-user "$T/out2" \
  && ok "a file without the password starts no server and names what is missing" || bad "a file without the password starts no server and names what is missing"
grep -q SEEDED-9f3a "$T/out" && bad "the seeded value reached the trace" || ok "the seeded value is not in the trace"

outside="$(sed '/# secret-read: begin/,/# secret-read: end/d' "$B" | grep -v '^\s*#')"
shm="$(grep -nE '/dev/shm' <<< "$outside" | grep -vE '\[ (! )?-f /dev/shm/sccache\.env \]')"
if [ -n "$shm" ]; then
    bad "/dev/shm is read outside the block: $(head -n 2 <<< "$shm")"
else ok "/dev/shm only tested for, never read, outside the block"; fi
if grep -qE '\$\{?[A-Z_]*(PASSWORD|TOKEN|SECRET)' <<< "$outside"; then bad "a secret variable is expanded outside the block"; else ok "no secret variable expanded outside the block"; fi
if grep -qE '(^|[;&|[:space:]])(env|printenv|declare -p|export -p|set)[[:space:]]*($|[;&|>])|env -0|/proc/[^ ]*/environ' <<< "$outside"; then bad "the build prints its environment"; else ok "the build never prints its environment"; fi

echo "$FAILS failure(s)"; [ "$FAILS" -eq 0 ]
