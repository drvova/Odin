#!/usr/bin/env bash
# The gates for a machine without FTLC: builds the Safe Odin compiler with the host `odin` and runs the fixtures
# with `--backend=cc`. Needs nothing beyond bash 3.2 and a C compiler, so it works on macOS and in Git Bash.
#
#   tools/check_native.sh            CC names the C compiler, HOST_ODIN the host compiler
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
EXE=; case $(uname -s) in MINGW*|MSYS*|CYGWIN*) EXE=.exe;; esac
HOST_ODIN=${HOST_ODIN:-$ROOT/odin$EXE}
ODIN=$ROOT/safe_odin/build/odin$EXE
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
command -v cygpath >/dev/null && WORK=$(cygpath -m "$WORK")
export ODIN_CACHE_DIR="$WORK/cache" NO_COLOR=1
PASS=0 FAIL=0

# report <status> <description> <log>
report() {
	if [ "$1" = 0 ]; then PASS=$((PASS+1)); printf '  ok    %s\n' "$2"
	else FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$2"; sed 's/^/        | /' "$3" | head -40; fi
}

mkdir -p safe_odin/build "$WORK/stage0"
"$HOST_ODIN" build tools/bootstrap -out:"$WORK/bootstrap$EXE" -vet -o:minimal &&
"$WORK/bootstrap$EXE" safe_odin/src "$WORK/stage0" tools/bootstrap &&
"$HOST_ODIN" build "$WORK/stage0/src" -collection:safe="$WORK/stage0/std" -out:"$ODIN" -vet -o:minimal ||
	{ echo "check_native.sh: the compiler does not build"; exit 1; }

"$ODIN" check --tree-only safe_odin >"$WORK/log" 2>&1; report $? "the compiler's own source tree obeys the rule" "$WORK/log"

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

echo "Programs"
cp -R tests/phase5_codegen "$WORK/programs"
for d in "$WORK"/programs/E*/ "$WORK"/programs/runs/*/; do
	d=${d%/}; want=0; [ -f "$d/panic.txt" ] && want=101
	for mode in debug release; do
		"$ODIN" run --backend=cc $([ $mode = release ] && echo --release) "$d" >"$WORK/out" 2>"$WORK/log" </dev/null; rc=$?
		[ $rc = $want ] && cmp -s "$d/expected.txt" "$WORK/out" && ! grep -q 'runtime error' "$WORK/log"; ok=$?
		[ $ok = 0 ] || { echo "exit code $rc, not $want"; diff "$d/expected.txt" "$WORK/out"; } >>"$WORK/log"
		report $ok "$(basename "$d") $mode" "$WORK/log"
	done
done

echo "total: $PASS passed, $FAIL failed"
[ $FAIL = 0 ]
