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
# default), OUT a directory for the stages. Works with bash 3.2, on Linux, macOS and in Git Bash.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
EXE=; case $(uname -s) in MINGW*|MSYS*|CYGWIN*) EXE=.exe;; esac
HOST_ODIN=${HOST_ODIN:-$([ -x "./odin$EXE" ] && echo "$ROOT/odin$EXE" || command -v odin || true)}
OUT=${OUT:-safe_odin/build/bootstrap}
[ -n "$HOST_ODIN" ] || { echo "bootstrap.sh: no host odin; run ./build_odin.sh release first"; exit 2; }
fail() { echo "bootstrap.sh: $1"; [ $# = 1 ] || tail -40 "$2"; exit 1; }

mkdir -p "$OUT" safe_odin/build || exit 2
rm -rf "$OUT/stage0" "$OUT/c1" "$OUT/c2" "$OUT/c3"; mkdir "$OUT/stage0" "$OUT/c1" "$OUT/c2" "$OUT/c3"

"$HOST_ODIN" build tools/bootstrap -out:"$OUT/translate$EXE" -vet -o:minimal &&
CC=${STAGE0_CC:-${CC:-}} "$OUT/translate$EXE" safe_odin/src "$OUT/stage0" tools/bootstrap &&
"$HOST_ODIN" build "$OUT/stage0/src" -collection:safe="$OUT/stage0/std" -out:"$OUT/odin0$EXE" -vet -o:minimal ${EXE:+-extra-linker-flags:shell32.lib} ||
	fail "stage 0 does not build"

"$OUT/odin0$EXE" check --no-cache safe_odin >"$OUT/check.log" 2>&1 || fail "stage 0 does not accept the compiler's source" "$OUT/check.log"
for n in 1 2 3; do
	rm -f safe_odin/build/release/*.c
	"$OUT/odin$((n-1))$EXE" build --no-cache --release "$@" -o "$OUT/odin$n$EXE" safe_odin >"$OUT/build$n.log" 2>&1 ||
		fail "stage $n does not build" "$OUT/build$n.log"
	cp safe_odin/build/release/*.c "$OUT/c$n/"
done
[ -s "$OUT/c1/odin.c" ] || fail "stage 1 left no C23"
for n in 2 3; do diff -r "$OUT/c1" "$OUT/c$n" >"$OUT/diff.log" 2>&1 || fail "stage $((n-1)) does not emit the same C23 as stage 0" "$OUT/diff.log"; done

cp "$OUT/odin2$EXE" "$OUT/odin.new$EXE" && mv -f "$OUT/odin.new$EXE" "safe_odin/build/odin$EXE" || exit 1
echo "bootstrap.sh: stages 1 to 3 emit the same C23, $(cat "$OUT"/c1/*.c | wc -c | tr -d ' ') bytes"
