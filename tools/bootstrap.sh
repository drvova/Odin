#!/usr/bin/env bash
# Builds the Safe Odin compiler with itself, in three stages, and proves that nothing changes any more.
#
#   tools/bootstrap.sh [--backend=cc]      leaves the result in safe_odin/build/odin
#
#   odin0   tools/bootstrap writes the source as stock Odin, and a stock `odin` compiles that
#   odin1   what odin0 makes of the source itself, which it has to accept without an error
#   odin2   what odin1 makes of it
#   odin3   what odin2 makes of it; only there to be compared
#
# The C23 of all three has to be the same to the byte. HOST_ODIN names the stock compiler (./odin or PATH by
# default), OUT a directory
# for the stages, seen from the repository. Works with bash 3.2, on Linux, macOS and in Git Bash.
set -u
unset CDPATH
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
EXE=; case $(uname -s) in MINGW*|MSYS*|CYGWIN*) EXE=.exe;; esac
HOST_ODIN=${HOST_ODIN:-$([ -x "./odin$EXE" ] && echo "$ROOT/odin$EXE" || command -v odin || true)}
OUT=${OUT:-safe_odin/build/bootstrap}
[ -n "$HOST_ODIN" ] || { echo "bootstrap.sh: no host odin; run ./build_odin.sh release first"; exit 2; }
fail() { echo "bootstrap.sh: $1"; [ $# = 1 ] || tail -40 "$2"; exit 1; }

mkdir -p "$OUT" safe_odin/build || exit 2
mkdir "$OUT/lock" 2>/dev/null || fail "another one is running in $OUT, or was killed there; remove $OUT/lock then"
trap 'rmdir "$OUT/lock"' EXIT
trap 'exit 1' INT TERM
# Nothing of an earlier run may pass for the result of this one.
rm -rf "$OUT/stage0" "$OUT/source" "$OUT/c1" "$OUT/c2" "$OUT/c3" || exit 2
rm -f "$OUT/translate$EXE" "$OUT/odin0$EXE" "$OUT/odin1$EXE" "$OUT/odin2$EXE" "$OUT/odin3$EXE" || exit 2
mkdir "$OUT/stage0" "$OUT/source" "$OUT/c1" "$OUT/c2" "$OUT/c3" || exit 2
# All stages compile one copy, which nobody edits or builds in meanwhile.
cp -R safe_odin/src safe_odin/odin.toml "$OUT/source/" || exit 2

"$HOST_ODIN" build tools/bootstrap -out:"$OUT/translate$EXE" -vet -o:minimal &&
CC=${STAGE0_CC:-${CC:-}} "$OUT/translate$EXE" "$OUT/source/src" "$OUT/stage0" tools/bootstrap &&
"$HOST_ODIN" build "$OUT/stage0/src" -collection:safe="$OUT/stage0/std" -out:"$OUT/odin0$EXE" -vet -o:minimal ${EXE:+-extra-linker-flags:shell32.lib} ||
	fail "stage 0 does not build"

"$OUT/odin0$EXE" check --no-cache "$OUT/source" >"$OUT/check.log" 2>&1 || fail "stage 0 does not accept the compiler's source" "$OUT/check.log"
for n in 1 2 3; do
	rm -rf "$OUT/source/build"
	"$OUT/odin$((n-1))$EXE" build --no-cache --release "$@" -o "$OUT/odin$n$EXE" "$OUT/source" >"$OUT/build$n.log" 2>&1 &&
		[ -x "$OUT/odin$n$EXE" ] && cp "$OUT"/source/build/release/*.c "$OUT/c$n/" || fail "stage $n does not build" "$OUT/build$n.log"
done
[ -s "$OUT/c1/odin.c" ] || fail "stage 1 left no C23"
for n in 2 3; do diff -r "$OUT/c1" "$OUT/c$n" >"$OUT/diff.log" 2>&1 || fail "stage $((n-1)) does not emit the same C23 as stage 0" "$OUT/diff.log"; done

cp "$OUT/odin2$EXE" "$OUT/odin.new$EXE" && mv -f "$OUT/odin.new$EXE" "safe_odin/build/odin$EXE" || exit 1
echo "bootstrap.sh: stages 1 to 3 emit the same C23, $(cat "$OUT"/c1/*.c | wc -c | tr -d ' ') bytes"
