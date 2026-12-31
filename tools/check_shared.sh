# Sourced by check.sh and by check_native.sh: phase gates that need only the compiler, so that they run on
# every platform. Bash 3.2 has to understand them. BACKEND is empty for the compiler's own choice.

# `odin fmt`.
phase9() {
	local T="$WORK/phase9" n d links
	mkdir "$T"
	# What every rule makes of a file written as badly as possible, and that spaces have no say in it.
	cp tests/phase9_fmt/F01_everything/input.odin "$T/F01.odin"
	run fmt1 fmt "$T/F01.odin"
	diff -u tests/phase9_fmt/F01_everything/expected.odin "$T/F01.odin" >"$WORK/fmt.diff" 2>&1
	want "F01 every construct, comment and blank line comes out as expected" "$WORK/fmt.diff" test $? = 0
	run fmt2 fmt --check "$T/F01.odin"
	want "fmt --check exits with 0 on a formatted file and prints nothing" "$WORK/fmt2.out" test "$(rc fmt2)" = 0 -a ! -s "$WORK/fmt2.out" -a ! -s "$WORK/fmt2.err"
	mkdir "$T/list"; cp tests/phase9_fmt/F01_everything/input.odin "$T/list/b.odin"; cp "$T/F01.odin" "$T/list/a.odin"; cp "$T/list/b.odin" "$T/list/c.odin"
	( cd "$T/list" && "$ODIN" fmt --check >"$WORK/fmt3.out" 2>"$WORK/fmt3.err"; echo $? >"$WORK/fmt3.rc" )
	want "fmt --check lists what is not formatted, exits with 1 and changes nothing" "$WORK/fmt3.out" test "$(rc fmt3) $(tr '\n' ' ' <"$WORK/fmt3.out")" = "1 b.odin c.odin " -a -z "$(cmp tests/phase9_fmt/F01_everything/input.odin "$T/list/b.odin" 2>&1)"
	run fmt_own fmt --check safe_odin
	want "the compiler's own source is formatted" "$WORK/fmt_own.out" test "$(rc fmt_own)" = 0
	mkdir "$T/flat"; for d in $(find safe_odin/src -name '*.odin'); do
		grep -q '`$\|/\*' "$d" || { n=$(echo "$d" | tr / _); sed 's/^[[:blank:]]*//; s/  *\([:=]\)/ \1/' "$d" >"$T/flat/$n"; cp "$d" "$T/flat/$n.want"; }
	done
	run fmt_flat fmt "$T/flat"
	for d in "$T"/flat/*.odin; do cmp "$d.want" "$d"; done >"$WORK/log" 2>&1
	want "it comes out the same after its indentation is taken away" "$WORK/log" test ! -s "$WORK/log" -a "$(ls "$T/flat" | wc -l)" -gt 60

	# Every fixture there is: once formatted, nothing changes any more, and no token or comment is ever lost.
	mkdir "$T/all"; cp -R tests/phase* "$T/all/"; find "$T/all" -type l -exec rm {} +
	run fmt_all fmt "$T/all"; run fmt_again fmt --check "$T/all"
	n=$(($(find "$T/all" -name '*.odin' | wc -l) - $(grep -c ' --> .*:[0-9]*:[0-9]*$' "$WORK/fmt_all.err")))
	want "formatting twice is formatting once, for the more than 200 fixtures that can be read" "$WORK/fmt_again.out" test ! -s "$WORK/fmt_again.out" -a $n -gt 200 -a "$(grep -c Formatted "$WORK/fmt_all.err")" -gt 50
	want "no file is one that cannot be formatted without changing it" "$WORK/fmt_all.err" test "$(grep -c 'bug in the formatter' "$WORK/fmt_all.err")" = 0

	# Only places in the source may differ in what the compiler makes of a formatted program; they are also
	# part of the names of anonymous procedures and local types.
	places() { sed -E 's/[0-9]+:[0-9]+/L/g; s/_(at|lit)[0-9]+/_\1/g; s/_h[0-9a-f]{16}/_h/g; s,/(was|now)/,/,' "$1"; }
	mkdir "$T/was" "$T/now"
	for d in tests/phase3_types/pass/* tests/phase4_safety/pass/* tests/phase5_codegen/E* tests/phase5_codegen/runs/*; do
		[ -d "$d" ] || continue
		n=$(basename "$d"); cp -R "$d" "$T/was/$n"; cp -R "$d" "$T/now/$n"
	done
	run fmt_now fmt "$T/now"
	for d in "$T"/was/*; do
		n=$(basename "$d")
		for t in was now; do ( cd "$T/$t" && "$ODIN" check --no-cache --dump-mir "$n" >"$WORK/$t.mir" 2>"$WORK/$t.err" ); places "$WORK/$t.mir" >"$WORK/$t.txt"; done
		cmp "$WORK/was.txt" "$WORK/now.txt" || cat "$WORK/now.err"
		grep -q . "$WORK/was.txt" || echo "$n: no MIR"
	done >"$WORK/log" 2>&1
	want "$(ls "$T/was" | wc -l | tr -d ' ') programs keep their MIR when they are formatted" "$WORK/log" test ! -s "$WORK/log"
	for d in "$T"/was/E*; do
		n=$(basename "$d")
		for t in was now; do ( cd "$T/$t" && "$ODIN" build --no-cache ${BACKEND:+--backend=$BACKEND} "$n" >/dev/null 2>"$WORK/$t.err" ) & done; wait
		for t in was now; do cat "$T/$t/$n"/build/debug/*.c >"$WORK/$t.c"; places "$WORK/$t.c" >"$WORK/$t.txt"; done
		cmp "$WORK/was.txt" "$WORK/now.txt"
	done >"$WORK/log" 2>&1
	want "$(ls -d "$T"/was/E* | wc -l | tr -d ' ') programs keep their C23 when they are formatted" "$WORK/log" test ! -s "$WORK/log"

	# What cannot be read is left as it is, and the rest is formatted all the same.
	mkdir "$T/broken"; printf 'package a\nx::1\n' >"$T/broken/good.odin"; printf 'package a\nx :: ( 1\n' >"$T/broken/bad.odin"; cp "$T/broken/bad.odin" "$T/bad.want"
	run fmt_bad fmt "$T/broken"
	want "a file with a syntax error is reported and left alone" "$WORK/fmt_bad.err" test "$(rc fmt_bad) $(grep -c 'error\[E0001\]' "$WORK/fmt_bad.err") $(sed -n 2p "$T/broken/good.odin")" = "1 1 x :: 1" -a -z "$(cmp "$T/bad.want" "$T/broken/bad.odin" 2>&1)" -a "$(ls "$T/broken" | wc -l | tr -d ' ')" = 2

	# Links never lead out of the project.
	mkdir -p "$T/outside/dir" "$T/project/src/sub" "$T/project/build/x"
	for d in outside/file outside/dir/a project/src/in project/build/x/made; do printf 'package a\nx::1\n' >"$T/$d.odin"; done
	printf '[package]\nname = "project"\n' >"$T/project/odin.toml"
	( cd "$T/project/src" && ln -s ../../outside/file.odin link.odin && ln -s ../../../outside/dir sub/linked && ln -s in.odin same.odin )
	run fmt_link fmt "$T/project"
	links="$(grep -c 'leads out of the project' "$WORK/fmt_link.err")"
	want "links out of the project are refused, in every directory" "$WORK/fmt_link.err" test "$(rc fmt_link) $links" = "1 2"
	run fmt_link1 fmt "$T/project/src/link.odin"; run fmt_link2 fmt "$T/project/src/sub/linked"; run fmt_link3 fmt "$T/project/src/sub/linked/a.odin"
	( cd "$T/project/src" && "$ODIN" fmt sub/linked/a.odin link.odin ) >"$WORK/fmt_link4.err" 2>&1; echo $? >"$WORK/fmt_link4.rc"
	want "also when they are named, or on the way to what is named" "$WORK/fmt_link3.err" test "$(rc fmt_link1)$(rc fmt_link2)$(rc fmt_link3)$(rc fmt_link4) $(cat "$WORK"/fmt_link[1-4].err | grep -c 'leads out of the project')" = "1111 5"
	want "nothing outside was touched" /dev/null test "$(cat "$T/outside/file.odin" "$T/outside/dir/a.odin" | grep -c 'x::1')" = 2
	want "nor in build/, while the file inside was formatted and its link still is one" /dev/null test "$(sed -n 2p "$T/project/src/in.odin")|$(sed -n 2p "$T/project/build/x/made.odin")" = "x :: 1|x::1" -a -h "$T/project/src/same.odin"
	case $(uname -s) in MINGW*|MSYS*|CYGWIN*) ;; *)
		printf 'package a\nx::1\n' >"$T/run.odin"; chmod 750 "$T/run.odin"; run fmt_mode fmt "$T/run.odin"
		want "a file keeps its permissions" /dev/null test "$(ls -l "$T/run.odin" | cut -c1-10) $(sed -n 2p "$T/run.odin")" = "-rwxr-x--- x :: 1";;
	esac
}
