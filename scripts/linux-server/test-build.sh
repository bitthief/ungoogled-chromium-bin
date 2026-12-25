#!/usr/bin/env bash
# test-build.sh - build.sh on stubs in a made-up /w: who may own the credentials' file, the output folder emptied before anything
# can refuse or fail, a rerun that keeps its steps, another commit or pin that repeats them. No root, no network, nothing compiled.
# build.sh runs as a copy moved to a temp folder; a copy that is not wholly moved is refused before anything of it runs.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; FAILS=0
D="$(mktemp -d)"; [[ $D =~ ^/[A-Za-z0-9._/-]+$ ]] || { echo "REFUSED: no temp folder with a plain path ('$D'); nothing was run" >&2; exit 2; }
trap 'rm -rf -- "$D"' EXIT; : > "$D/out"
ok() { echo "  [PASS] $1"; }; bad() { echo "  [FAIL] $1"; tail -n 5 "$D/out" | sed 's/^/      /'; FAILS=$((FAILS + 1)); }
is() { local n="$1"; shift; if "$@"; then ok "$n"; else bad "$n"; fi; }
A="$(printf 'a%.0s' {1..40})"; B="$(printf 'b%.0s' {1..40})"; C="$(printf 'c%.0s' {1..40})"; W="$D/w"; O="$W/out"; mkdir "$D/bin"; echo 'flags : avx2' > "$D/cpuinfo"
# the copy without its comment lines, so that what is checked is all that runs
move() { sed -e '/^[[:space:]]*#/d' -e "s#W=/w;#W=$W;#" -e "s#/dev/shm/sccache.env#$D/sccache.env#g" -e "s#/proc/cpuinfo#$D/cpuinfo#" "$1" > "$2"; }
# is a copy wholly moved? As root on the build server one that is not would empty the real /w/out and /w/repo. It only reads; a
# count that cannot be made is a no. In $t the temp folder is an @, so a /w, /dev/shm or cpuinfo without one is a real path
moved() {
  local t; t="$(cat -- "$1")"; t="${t//"$D"/@}"
  [ "$(grep -oE '(^|[^A-Za-z0-9_])W\+?=' <<< "$t" | wc -l)" = 1 ] && grep -qE '(^|; )W=@/w;' <<< "$t" || { echo "W is not set once, to the temp folder"; return 1; }
  [ "$(grep -cE '(^|[^@A-Za-z0-9_])/w([^A-Za-z0-9_-]|$)' <<< "$t")" = 0 ] || { echo "a path in the real /w is left"; return 1; }
  grep -qF '@/sccache.env' <<< "$t" && [ "$(grep -cE '/dev/+shm|sccache\.env' <<< "${t//@\/sccache.env/}")" = 0 ] || { echo "the credentials' file is not the temp folder's"; return 1; }
  grep -qF '@/cpuinfo' <<< "$t" && [ "$(grep -c cpuinfo <<< "${t//@\/cpuinfo/}")" = 0 ] || { echo "cpuinfo is not the temp folder's"; return 1; }
}
gate() { local why; why="$(moved "$1")" || { echo "REFUSED: the copy of build.sh is not wholly moved to the temp folder: $why. Nothing of it was run" >&2; exit 2; }; }
move "$HERE/build.sh" "$D/build.sh"; gate "$D/build.sh"
V="$(sed -n 's/^V=\([0-9.]*\);.*/\1/p' "$HERE/build.sh")"; U="$(sed -n 's/.*UNGOOGLED_COMMIT=\([0-9a-f]\{40\}\)$/\1/p' "$HERE/build.sh")"
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$D/bin/$1"; chmod +x "$D/bin/$1"; }
for s in systemctl mkswap swapon python3 chown; do stub "$s" "echo '$s' \"\$*\" >> '$D/log'"; done
stub apt-get 'echo "apt-get $*" >> "'"$D"'/log"; [ "$1" != update ] || [ ! -e "'"$D"'/locked" ] || exit 100'
stub fallocate 'touch "${@: -1}"'
stub stat "cat '$D/owner'"
stub curl 'u="${@: -1}"; echo x > "${u##*/}"'
stub sha256sum '[ "$1" != -c ] || exit 0; exec /usr/bin/sha256sum "$@"'
stub tar 'echo x > sccache'
echo "$U" > "$D/ungoogled"
stub git 'case "$*" in
  clone*/_ours) d="${@: -1}"; mkdir -p "$d/scripts/linux-server"; [ -e "'"$D"'/older" ] || touch "$d/scripts/linux-server/compile.sh";;
  clone*) d="${@: -1}"; mkdir -p "$d"/{ungoogled-chromium,package,docker,build}; echo '"$V"' > "$d/ungoogled-chromium/chromium_version.txt"
    echo "mkdir -p $d/build/release; truncate -s 60M $d/build/release/ungoogled-chromium-'"$V"'-1-x86_64_linux.tar.xz $d/build/release/ungoogled-chromium-'"$V"'-1-x86_64.AppImage" > "$d/package/docker-package.sh";;
  *rev-parse*) cat "'"$D"'/ungoogled";;
esac'
stub docker 'echo "docker $*" >> "'"$D"'/log"; case "$*" in
  *compile.sh) [ ! -e "'"$D"'/fail" ] || exit 1; b="'"$W"'/repo/build"; mkdir -p "$b/src/out/Default"; echo args > "$b/src/out/Default/args.gn"; echo compilers > "$b/versions.txt"
    case "$*" in *sccache.env:ro*) echo stats > "$b/sccache.stats";; esac;;
esac'
run() { local s="${2:-$D/build.sh}"; gate "$s"; : > "$D/log"; PATH="$D/bin:$PATH" OURS_COMMIT="$1" bash "$s" > "$D/out" 2>&1; rc=$?; }
old() { mkdir -p "$O"; echo old > "$O/old.tar.xz"; }
steps() { grep -c "_prepare_only=true" "$D/log"; }
empty() { [ -d "$O" ] && [ -z "$(ls -A "$O")" ]; }

# build.sh respelled, as data: each copy is only read, never run
while IFS='|' read -r n e; do
  sed "$e" "$HERE/build.sh" > "$D/respelled"; move "$D/respelled" "$D/copy"
  if cmp -s "$D/respelled" "$HERE/build.sh" || moved "$D/copy" > /dev/null; then bad "refused: $n"; else ok "refused: $n"; fi
done <<'E'
W="/w"|s#W=/w;#W="/w";#
W=/w and a space|s#W=/w;#W=/w ;#
W with /w as its default|s#W=/w;#W=${W:-/w};#
a second W=/w|s#^V=.*#&\nW=/w#
a folder named by its full path|s#OUT=$W/out#OUT=/w/out#
a folder with /w/out as its default|s#OUT=$W/out#OUT=${OUT:-/w/out}#
the credentials' path respelled|s#/dev/shm/#/dev//shm/#g
the credentials' folder in a variable|s#/dev/shm/#$SHM/#g
cpuinfo's path respelled|s#/proc/cpuinfo#/proc//cpuinfo#
an empty file|d
E

echo '1000:1000 600' > "$D/owner"
run "$A"; is "a first run ends" [ "$rc" = 0 ]; is "  its files are listed in SHA256SUMS" [ "$(wc -l < "$O/SHA256SUMS")" = 4 ]
is "  versions.txt names the patches' commit" grep -qx "patches $A" "$O/versions.txt"; is "  without the cache: no statistics" [ ! -e "$O/sccache.stats" ]
old; run "$A"; is "a rerun keeps the prepared tree" [ "$rc $(steps)" = "0 0" ]; is "  and no file of the run before" [ ! -e "$O/old.tar.xz" ]
run "$B"; is "another commit prepares again" [ "$rc $(steps)" = "0 1" ]; is "  and is the one named" grep -qx "patches $B" "$O/versions.txt"
touch "$D/locked"; rm "$W/st/pkgs.done"; run "$B"; is "a package list that is not updated stops the run" [ "$rc $(cat "$D/log")" = "100 apt-get update -q" ]; is "  and leaves no stamp" [ ! -e "$W/st/pkgs.done" ]
rm "$D/locked"; run "$B"; is "  so the next run installs" [ "$rc $(grep -c '^apt-get install ' "$D/log")" = "0 1" ]
old; touch "$D/older"; run "$C"; is "a commit without compile.sh: refused, and named" [ "$rc $(grep -c "^OURS_COMMIT $C has no .*compile.sh" "$D/out")" = "2 1" ]
is "  before the prepare step's container" [ "$(steps)" = 0 ]; is "  with an empty folder" empty
rm "$D/older"; run "$C"; is "  and no stamp: the next run prepares" [ "$rc $(steps)" = "0 1" ]
for p in UPSTREAM_COMMIT UNGOOGLED_COMMIT CHROMIUM_SHA256 SCCACHE_SHA256; do
  run "$B"; sed -E "s/(^|[^A-Z_])$p=[0-9a-f]+/\1$p=$C/" "$D/build.sh" > "$D/pin.sh"; [ "$p" != UNGOOGLED_COMMIT ] || echo "$C" > "$D/ungoogled"
  run "$B" "$D/pin.sh"; is "another $p alone prepares again" [ "$(grep -c "$p=$C" "$D/pin.sh") $rc $(steps)" = "1 0 1" ]; echo "$U" > "$D/ungoogled"
done
run "$B"; old; touch "$D/fail"; run "$B"; is "a compile that fails leaves an empty folder" empty; is "  and the exit code says so" [ "$rc" != 0 ]; rm "$D/fail"
touch "$D/sccache.env"; run "$B"; is "with the cache: its statistics" [ -s "$O/sccache.stats" ]
rm "$D/sccache.env"; run "$B"; is "without it again: not the old statistics" [ "$rc" = 0 -a ! -e "$O/sccache.stats" ]
touch "$D/sccache.env"
for w in '0:0 600' '1000:1000 644' '1000:0 600'; do echo "$w" > "$D/owner"; old; run "$B"; is "credentials that are $w: refused" [ "$rc" = 2 ]; is "  before any step" [ ! -s "$D/log" ]; is "  with an empty folder" empty; done
rm "$D/sccache.env"; old; run abc; is "a short commit: refused" [ "$rc" = 2 ]; is "  with an empty folder" empty
old; echo 'flags : sse2' > "$D/cpuinfo"; run "$B"; is "a CPU without AVX2: refused" [ "$rc" = 2 ]; is "  with an empty folder" empty
echo "$FAILS failure(s)"; [ "$FAILS" -eq 0 ]
