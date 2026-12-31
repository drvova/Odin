#!/usr/bin/env bash
# Phase gates for the Safe Odin compiler in safe_odin/.
#
#   tools/check.sh            run every gate
#   tools/check.sh 1 4        run only the named gates
#   tools/check.sh --extended-fuzz[=15000] [8]
#                             fuzz with this many mutants instead of 500
#
# Needs a host `odin` (HOST_ODIN, ./odin or PATH; ./build_odin.sh makes one) and `ftlc` (FTLC or PATH).
set -u
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"

HOST_ODIN=${HOST_ODIN:-$([ -x ./odin ] && echo "$ROOT/odin" || command -v odin || true)}
export FTLC=${FTLC:-$(command -v ftlc || true)}
ODIN="$ROOT/safe_odin/build/odin"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export ODIN_CACHE_DIR="$WORK/cache" NO_COLOR=1
PASS=0 FAIL=0
EXTENDED_FUZZ="" ARGS=""
for arg in "$@"; do case $arg in
	--extended-fuzz)   EXTENDED_FUZZ=15000;;
	--extended-fuzz=*) EXTENDED_FUZZ=${arg#*=};;
	[1-8])             ARGS="$ARGS $arg";;
	*) echo "check.sh: unknown argument \`$arg\`"; exit 2;;
esac; done

ok()  { PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; [ $# -gt 1 ] && sed 's/^/        | /' "$2"; return 0; }
# want <description> <logfile> <command...>: the command's exit status decides.
want() { local d=$1 log=$2; shift 2; if "$@"; then ok "$d"; else bad "$d" "$log"; fi; }

# run <name> <args...>: runs the compiler, leaving $WORK/<name>.{out,err,rc}.
run() { local n=$1; shift; "$ODIN" "$@" >"$WORK/$n.out" 2>"$WORK/$n.err" </dev/null; echo $? >"$WORK/$n.rc"; }
rc()  { cat "$WORK/$1.rc"; }

# A diagnosed failure: exit status 1 (a crash of the compiler is >= 128) and exactly this code, nothing else.
rejects() { [ "$(rc "$1")" = 1 ] && [ "$(grep -o '^error\[E[0-9]*\]' "$WORK/$1.err" | sort -u)" = "error[$2]" ]; }
# snapshot <name> <file>: what run <name> reported is <file>, to the letter. UPDATE_SNAPSHOTS=1 rewrites the file.
snapshot() {
	sed "s|$ROOT|<root>|g" "$WORK/$1.err" >"$WORK/$1.snap"
	[ -z "${UPDATE_SNAPSHOTS:-}" ] || cp "$WORK/$1.snap" "$2"
	diff -u "$2" "$WORK/$1.snap" >"$WORK/snap.diff" 2>&1
	want "$3" "$WORK/snap.diff" test $? = 0 -a "$(rc "$1")" = 1
}
passes()  { [ "$(rc "$1")" = 0 ] && ! grep -q '^error' "$WORK/$1.err"; }

# stage0 <source> <scratch directory> <executable>: the compiler's source is Safe Odin; tools/bootstrap
# writes it as stock Odin, which the host can build.
stage0() {
	mkdir -p "$2" &&
	"$HOST_ODIN" build tools/bootstrap -out:"$2/bootstrap" -vet -o:minimal &&
	"$2/bootstrap" "$1" "$2" tools/bootstrap &&
	"$HOST_ODIN" build "$2/src" -collection:safe="$2/std" -out:"$3" -vet -o:minimal
}

build_compiler() {
	[ -n "$HOST_ODIN" ] || { echo "check.sh: no host odin; run ./build_odin.sh release first"; exit 2; }
	mkdir -p safe_odin/build
	stage0 safe_odin/src "$WORK/stage0" "$ODIN" || { echo "check.sh: the compiler does not build"; exit 1; }
}

source "$ROOT/tools/check_phases.sh"

# Phases share nothing but the compiler, so they run side by side, each in a directory of its own.
run_phase() {
	WORK="$WORK/p$1"; mkdir "$WORK"; export ODIN_CACHE_DIR="$WORK/cache"
	echo "Phase $1"
	"phase$1"
	echo "  phase $1: $PASS passed, $FAIL failed (${SECONDS}s)"
	echo "$PASS $FAIL" >"$WORK.count"
}

build_compiler
PHASES=${ARGS:-1 2 3 4 5 6 7 8}
for phase in $PHASES; do
	[ "$phase" != 8 ] || wait # the fuzzer keeps all processors busy, and to a time limit
	( trap - EXIT; SECONDS=0; run_phase "$phase" ) >"$WORK/p$phase.log" 2>&1 &
done
wait
for phase in $PHASES; do
	cat "$WORK/p$phase.log"
	read -r p f <"$WORK/p$phase.count" || { echo "  FAIL  phase $phase did not finish"; p=0 f=1; }
	PASS=$((PASS+p)) FAIL=$((FAIL+f))
done
echo "total: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
