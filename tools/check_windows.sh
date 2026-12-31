#!/usr/bin/env bash
# Builds test programs for Windows with MinGW and really runs them, under Wine.
#
#   tools/check_windows.sh [compiler]     the Safe Odin compiler, safe_odin/build/odin by default
#   TESTS="E22_files" TESTS_ONLY=1        some of the programs, and not the compiler itself
#
# UPDATE=1 rewrites what the programs in tests/phase5_windows are expected to print.
set -u
unset CDPATH
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
ODIN=$(realpath "${1:-safe_odin/build/odin}")
GCC=x86_64-w64-mingw32-gcc
WINE=$(command -v wine64 || command -v wine || ls /usr/lib/wine/wine64 2>/dev/null)
command -v $GCC >/dev/null || { echo "check_windows.sh: skipped, there is no $GCC"; exit 0; }
[ -n "$WINE" ] || { echo "check_windows.sh: skipped, there is no wine"; exit 0; }
[ -x "$ODIN" ] || { echo "check_windows.sh: there is no compiler at $ODIN"; exit 2; }

# Debian's and Ubuntu's Wine 9 crashes where this directory is missing, as it often is in containers. It gets
# one in a mount namespace of its own, which nothing outside of this script sees.
if [ ! -d "/run/user/$(id -u)" ] && [ -z "${CHECK_WINDOWS_INSIDE:-}" ] && unshare -rm true 2>/dev/null; then
	export CHECK_WINDOWS_INSIDE=1
	exec unshare $([ "$(id -u)" = 0 ] || echo -r) -m bash -c 'mount --make-rprivate / && mount -t tmpfs none /run && mkdir -p -m 700 "/run/user/$1" && shift && exec bash "$@"' - "$(id -u)" "$PWD/tools/check_windows.sh" "$ODIN"
fi

rm -rf safe_odin/build/windows/tests
mkdir -p safe_odin/build/windows/tests
WORK=$PWD/safe_odin/build/windows
export LC_ALL=C.UTF-8 WINEPREFIX=$WORK/prefix WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml=" ODIN_CACHE_DIR=$WORK/cache NO_COLOR=1
trap 'wineserver -k 2>/dev/null' EXIT # the one of this prefix
"$WINE" wineboot -i >/dev/null 2>&1

FAILED=0
TESTS=${TESTS:-"E20_strings E21_formats E22_files E23_processes W01_programs"}
for n in $TESTS; do
	d=$(ls -d tests/phase5_*/$n) t=$WORK/tests/$n
	cp -R "$d" "$t"
	"$ODIN" build --backend=gcc "$t" >"$t/log" 2>&1 || { echo "  FAIL  $n: does not build"; sed 's/^/        | /' "$t/log"; FAILED=1; continue; }
	for mode in "debug -O0" "release -O2"; do
		mkdir -p "$t/${mode% *}"
		if ! $GCC -std=c2x ${mode#* } -Wall -Wno-unused -fno-strict-aliasing -ffp-contract=off -D__USE_MINGW_ANSI_STDIO=1 "$t"/build/debug/*.c -o "$t/${mode% *}/$n.exe" >"$t/log" 2>&1; then
			echo "  FAIL  $n: MinGW rejects it (${mode% *})"; sed 's/^/        | /' "$t/log"; FAILED=1; continue
		fi
		( cd "$t/${mode% *}" && SAFE_ODIN_TEXT="ü 日本" WINEPATH="Z:$t/${mode% *}/tools ü" timeout 120 "$WINE" "$n.exe" </dev/null >out 2>err ); rc=$?
		[ -z "${UPDATE:-}" ] || case $d in tests/phase5_windows/*) cp "$t/${mode% *}/out" "$d/expected.txt";; esac
		if [ $rc = 0 ] && diff -u "$d/expected.txt" "$t/${mode% *}/out" >"$t/log" 2>&1; then echo "  ok    $n: ${mode% *}, under Wine"
		else echo "  FAIL  $n: ${mode% *}, exit code $rc"; { cat "$t/log"; head -5 "$t/${mode% *}/err"; } | sed 's/^/        | /'; FAILED=1; fi
	done
done

# The compiler itself, cross-compiled: under Wine it accepts its own source, and emits the C23 that it does here.
# Only the wrappers of vendored C differ, which name the directory of the cache.
if [ -z "${TESTS_ONLY:-}" ]; then
	t=$WORK/tests/compiler
	mkdir "$t"; cp -R safe_odin/src safe_odin/odin.toml "$t/"
	{ "$ODIN" build --no-cache --release --backend=gcc -o "$t/here" "$t" && mv "$t/build" "$t/build_here" &&
		CC=$GCC "$ODIN" build --no-cache --release --backend=cc -o "$t/odin.exe" "$t"; } >"$t/log" 2>&1 || { echo "  FAIL  the compiler does not build for Windows"; sed 's/^/        | /' "$t/log"; exit 1; }
	rm -rf "$t/build"
	( cd "$t" && export ODIN_CACHE_DIR="Z:$t/cache" && "$WINE" odin.exe check --no-cache . >check.out 2>check.err; echo $? >check.rc; "$WINE" odin.exe build --no-cache --release --backend=cc -o none.exe . >build.log 2>&1 )
	if [ "$(cat "$t/check.rc")" = 0 ] && [ "$(grep -c Checking "$t/check.err")" -ge 10 ]; then echo "  ok    odin.exe accepts the compiler, under Wine"
	else echo "  FAIL  odin.exe check, exit code $(cat "$t/check.rc")"; head -40 "$t/check.err" | sed 's/^/        | /'; FAILED=1; fi
	if cmp "$t/build_here/release/odin.c" "$t/build/release/odin.c" >"$t/log" 2>&1; then echo "  ok    odin.exe emits the compiler's C23 as on Linux, to the byte"
	else echo "  FAIL  odin.exe emits other C23"; cat "$t/log" "$t/build.log" | sed 's/^/        | /'; FAILED=1; fi
fi
exit $FAILED
