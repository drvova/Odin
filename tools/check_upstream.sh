#!/usr/bin/env bash
# The Safe Odin compiler against upstream's own code.
#
#   tools/check_upstream.sh              every tier
#   tools/check_upstream.sh 2 3          only these
#   tools/check_upstream.sh --update 1   and write tests/upstream_compat/REPORT.md anew
#
#   tier 1   `odin check` and `odin fmt` on everything in base/, core/ and vendor/, as it is and damaged: no crash, no
#            panic, no hang. What is not supported is counted, and has to be what the report says
#   tier 2   ports of five packages give the same results as the originals, to the bit
#   tier 3   the same for a port of encoding/json, which is also a package that can be published
#
# Uses safe_odin/build/odin, or bootstraps it first if it is not there. HOST_ODIN names the stock compiler, BACKEND=cc
# compares with the system's C compiler only. tools/check.sh runs tiers 2 and 3 as well.
set -u
unset CDPATH
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
EXE=; case $(uname -s) in MINGW*|MSYS*|CYGWIN*) EXE=.exe;; esac
HOST_ODIN=${HOST_ODIN:-$([ -x "./odin$EXE" ] && echo "$ROOT/odin$EXE" || command -v odin || true)}
ODIN=$ROOT/safe_odin/build/odin$EXE
BACKEND=${BACKEND:-}
UPDATE='' TIERS=''
for arg in "$@"; do case $arg in
	--update) UPDATE=1;;
	[1-3])    TIERS="$TIERS $arg";;
	*) echo "check_upstream.sh: unknown argument \`$arg\`"; exit 2;;
esac; done
[ -x "$ODIN" ] || HOST_ODIN="$HOST_ODIN" tools/bootstrap.sh ${BACKEND:+--backend=$BACKEND} || exit 1
python=$(command -v python3 || command -v python) || { echo "check_upstream.sh: no Python 3"; exit 2; }
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
export ODIN_CACHE_DIR="$WORK/cache" NO_COLOR=1
PASS=0 FAIL=0
want() {
	local d=$1 log=$2; shift 2
	if "$@"; then PASS=$((PASS+1)); printf '  ok    %s\n' "$d"
	else FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$d"; head -60 "$log" | sed 's/^/        | /'; fi
}
run() { local n=$1; shift; "$ODIN" "$@" >"$WORK/$n.out" 2>"$WORK/$n.err" </dev/null; echo $? >"$WORK/$n.rc"; }
rc() { cat "$WORK/$1.rc"; }
. tools/check_shared.sh

scan() { # scan <description> <arguments>
	local d=$1; shift
	"$python" tools/upstream_scan.py "$ODIN" "$@" >"$WORK/log" 2>&1
	want "$d: $(head -n 1 "$WORK/log")" "$WORK/log" test $? = 0
}
tier1() {
	local seed report=tests/upstream_compat/REPORT.md
	scan "no crash, panic or hang" packages --report "$WORK/report"
	scan "nor on a file by itself" files
	scan "nor from the formatter" format
	for seed in 1 2 3; do scan "nor on damaged files, seed $seed" damaged $seed; done
	[ -z "$UPDATE" ] || cp "$WORK/report" $report
	# On another system other files and branches count.
	[ "$(uname -sm)" = "Linux x86_64" ] || return 0
	diff -u $report "$WORK/report" >"$WORK/log"
	want "REPORT.md is what the compiler says now (--update writes it)" "$WORK/log" test $? = 0
}

T=$WORK/phase11; mkdir "$T"
for tier in ${TIERS:-1 2 3}; do echo "Tier $tier"; "tier$tier"; done
echo "total: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
