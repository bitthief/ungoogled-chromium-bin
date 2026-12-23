#!/usr/bin/env bash
# test-build.sh - build.sh on stubs in a made-up /w: who may own the credentials' file, the output folder emptied before anything
# can refuse or fail, a rerun that keeps its steps, another commit that repeats them. No root, no network, nothing compiled.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; FAILS=0; D="$(mktemp -d)"; trap 'rm -rf -- "$D"' EXIT
ok() { echo "  [PASS] $1"; }; bad() { echo "  [FAIL] $1"; tail -n 5 "$D/out" | sed 's/^/      /'; FAILS=$((FAILS + 1)); }
is() { local n="$1"; shift; if "$@"; then ok "$n"; else bad "$n"; fi; }
A="$(printf 'a%.0s' {1..40})"; B="$(printf 'b%.0s' {1..40})"; W="$D/w"; O="$W/out"; mkdir "$D/bin"; echo 'flags : avx2' > "$D/cpuinfo"
sed -e "s#W=/w;#W=$W;#" -e "s#/dev/shm/sccache.env#$D/sccache.env#g" -e "s#/proc/cpuinfo#$D/cpuinfo#" "$HERE/build.sh" > "$D/build.sh"
V="$(sed -n 's/^V=\([0-9.]*\);.*/\1/p' "$HERE/build.sh")"; U="$(sed -n 's/.*UNGOOGLED_COMMIT=\([0-9a-f]\{40\}\)$/\1/p' "$HERE/build.sh")"
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$D/bin/$1"; chmod +x "$D/bin/$1"; }
for s in apt-get systemctl mkswap swapon python3 chown; do stub "$s" "echo '$s' \"\$*\" >> '$D/log'"; done
stub fallocate 'touch "${@: -1}"'
stub stat "cat '$D/owner'"
stub curl 'u="${@: -1}"; echo x > "${u##*/}"'
stub sha256sum '[ "$1" != -c ] || exit 0; exec /usr/bin/sha256sum "$@"'
stub tar 'echo x > sccache'
stub git 'case "$*" in
  clone*/_ours) d="${@: -1}"; mkdir -p "$d/scripts/linux-server"; touch "$d/scripts/linux-server/compile.sh";;
  clone*) d="${@: -1}"; mkdir -p "$d"/{ungoogled-chromium,package,docker,build}; echo '"$V"' > "$d/ungoogled-chromium/chromium_version.txt"
    echo "mkdir -p $d/build/release; truncate -s 60M $d/build/release/ungoogled-chromium-'"$V"'-1-x86_64_linux.tar.xz $d/build/release/ungoogled-chromium-'"$V"'-1-x86_64.AppImage" > "$d/package/docker-package.sh";;
  *rev-parse*) echo '"$U"';;
esac'
stub docker 'echo "docker $*" >> "'"$D"'/log"; case "$*" in
  *compile.sh) [ ! -e "'"$D"'/fail" ] || exit 1; b="'"$W"'/repo/build"; mkdir -p "$b/src/out/Default"; echo args > "$b/src/out/Default/args.gn"; echo compilers > "$b/versions.txt"
    case "$*" in *sccache.env:ro*) echo stats > "$b/sccache.stats";; esac;;
esac'
run() { : > "$D/log"; PATH="$D/bin:$PATH" OURS_COMMIT="$1" bash "$D/build.sh" > "$D/out" 2>&1; rc=$?; }
old() { mkdir -p "$O"; echo old > "$O/old.tar.xz"; }
steps() { grep -c "_prepare_only=true" "$D/log"; }
empty() { [ -d "$O" ] && [ -z "$(ls -A "$O")" ]; }

echo '1000:1000 600' > "$D/owner"
run "$A"; is "a first run ends" [ "$rc" = 0 ]; is "  its files are listed in SHA256SUMS" [ "$(wc -l < "$O/SHA256SUMS")" = 4 ]
is "  versions.txt names the patches' commit" grep -qx "patches $A" "$O/versions.txt"; is "  without the cache: no statistics" [ ! -e "$O/sccache.stats" ]
old; run "$A"; is "a rerun keeps the prepared tree" [ "$rc $(steps)" = "0 0" ]; is "  and no file of the run before" [ ! -e "$O/old.tar.xz" ]
run "$B"; is "another commit prepares again" [ "$rc $(steps)" = "0 1" ]; is "  and is the one named" grep -qx "patches $B" "$O/versions.txt"
old; touch "$D/fail"; run "$B"; is "a compile that fails leaves an empty folder" empty; is "  and the exit code says so" [ "$rc" != 0 ]; rm "$D/fail"
touch "$D/sccache.env"; run "$B"; is "with the cache: its statistics" [ -s "$O/sccache.stats" ]
rm "$D/sccache.env"; run "$B"; is "without it again: not the old statistics" [ "$rc" = 0 -a ! -e "$O/sccache.stats" ]
touch "$D/sccache.env"
for w in '0:0 600' '1000:1000 644' '1000:0 600'; do echo "$w" > "$D/owner"; old; run "$B"; is "credentials that are $w: refused" [ "$rc" = 2 ]; is "  before any step" [ ! -s "$D/log" ]; is "  with an empty folder" empty; done
rm "$D/sccache.env"; old; run abc; is "a short commit: refused" [ "$rc" = 2 ]; is "  with an empty folder" empty
old; echo 'flags : sse2' > "$D/cpuinfo"; run "$B"; is "a CPU without AVX2: refused" [ "$rc" = 2 ]; is "  with an empty folder" empty
echo "$FAILS failure(s)"; [ "$FAILS" -eq 0 ]
