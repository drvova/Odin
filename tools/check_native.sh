#!/usr/bin/env bash
# The gates for a machine without FTLC: lets the Safe Odin compiler build itself and runs the fixtures with
# `--backend=cc`. Needs nothing beyond bash 3.2, a C compiler, curl and Python 3, so it works on macOS and in Git Bash.
#
#   tools/check_native.sh            CC names the C compiler, HOST_ODIN the host compiler, and
#                                    STAGE0_CC the one for the C parts of stage 0 if that has to be another
set -u
unset CDPATH
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
EXE=; case $(uname -s) in MINGW*|MSYS*|CYGWIN*) EXE=.exe;; esac
HOST_ODIN=${HOST_ODIN:-$ROOT/odin$EXE}
ODIN=$ROOT/safe_odin/build/odin$EXE
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
command -v cygpath >/dev/null && WORK=$(cygpath -m "$WORK")
export ODIN_CACHE_DIR="$WORK/cache" NO_COLOR=1
# `ln -s` of Git Bash would copy instead of making a link that Windows knows.
[ -z "$EXE" ] || export MSYS=winsymlinks:nativestrict
PASS=0 FAIL=0

# report <status> <description> <log>
report() {
	if [ "$1" = 0 ]; then PASS=$((PASS+1)); printf '  ok    %s\n' "$2"
	else FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$2"; sed 's/^/        | /' "$3" | head -40; fi
}

# Three stages, whose C23 has to be the same; it leaves the second one in safe_odin/build.
HOST_ODIN="$HOST_ODIN" OUT="$WORK/bootstrap" tools/bootstrap.sh --backend=cc || exit 1
"$ODIN" check --no-cache safe_odin >"$WORK/log" 2>&1; report $? "the compiler accepts its own source" "$WORK/log"

echo "Fixtures that have to be rejected, or to pass"
for d in tests/phase3_types/fail/*/ tests/phase4_safety/fail/*/; do
	want=$(sed -n '1s,^// expect: \(E[0-9]*\).*,\1,p' "$d/main.odin")
	"$ODIN" check --no-cache "$d" >"$WORK/log" 2>&1; rc=$?
	[ $rc = 1 ] && [ "$(sed -n 's/^error\[\(E[0-9]*\)\].*/\1/p' "$WORK/log" | sort -u)" = "$want" ]
	report $? "$(basename "$d") $want" "$WORK/log"
done
for d in tests/phase3_types/pass/*/ tests/phase4_safety/pass/*/; do
	"$ODIN" check --no-cache "$d" >"$WORK/log" 2>&1; report $? "$(basename "$d") passes" "$WORK/log"
done

# The gates that need nothing more than a compiler, in the words of tools/check.sh.
want() { d=$1 log=$2; shift 2; "$@"; report $? "$d" "$log"; }
run() { n=$1; shift; "$ODIN" "$@" >"$WORK/$n.out" 2>"$WORK/$n.err" </dev/null; echo $? >"$WORK/$n.rc"; }
rc() { cat "$WORK/$1.rc"; }
BACKEND=cc
. tools/check_shared.sh
echo "odin fmt"
phase9
echo "Registry"
phase10
echo "Upstream compatibility"
phase11
echo "Limits"
phase12

echo "Programs"
cp -R tests/phase5_codegen "$WORK/programs"
program() { # program <directory> <mode>: leaves $1.$2/{out,log,rc}
	mkdir "$1.$2"; cp -R "$1" "$1.$2/src"
	"$ODIN" run --backend=cc $([ $2 = release ] && echo --release) "$1.$2/src" >"$1.$2/out" 2>"$1.$2/log" </dev/null; echo $? >"$1.$2/rc"
}
PROGRAMS=$(ls -d "$WORK"/programs/E* "$WORK"/programs/runs/*)
n=0
for d in $PROGRAMS; do
	program "$d" debug & program "$d" release &
	n=$((n+1)); [ $((n%2)) = 1 ] || wait # four at a time
done; wait
for d in $PROGRAMS; do
	want=0; [ -f "$d/panic.txt" ] && want=101
	for mode in debug release; do
		log=$d.$mode/log rc=$(cat "$d.$mode/rc")
		[ "$rc" = $want ] && cmp -s "$d/expected.txt" "$d.$mode/out" && ! grep -q 'runtime error' "$log"; ok=$?
		[ $ok = 0 ] || { echo "exit code $rc, not $want"; diff "$d/expected.txt" "$d.$mode/out"; } >>"$log"
		report $ok "$(basename "$d") $mode" "$log"
	done
done

echo "total: $PASS passed, $FAIL failed"
[ $FAIL = 0 ]
