# Sourced by check.sh. One function per phase gate.

phase1() {
	local T=tests/phase1_tree n
	# N06 imports /tmp/ext: make sure that it exists, so only the rule can be what rejects it.
	local made_ext=; [ -e /tmp/ext ] || { mkdir /tmp/ext && printf 'package ext\n' > /tmp/ext/ext.odin && made_ext=1; }
	[ -L $T/N07/app/a/link ] || bad "N07 fixture: app/a/link must be a symlink"
	for n in N01 N02 N03 N04 N05 N06 N07 N08 N09 N10; do
		if [ $n = N08 ]; then run $n check -collection:ext=$T/N08/ext $T/$n/app; else run $n check $T/$n/app; fi &
	done
	run P01 check $T/P01/app & run P02 check $T/P02/app & run self check --tree-only safe_odin &
	run N08root check --tree-only $T/N08/app &
	wait
	[ -z "$made_ext" ] || { rm /tmp/ext/ext.odin && rmdir /tmp/ext; }
	local -A say=([N01]='parent traversal forbidden' [N02]='ancestor traversal forbidden' [N03]='sibling reference forbidden'
		[N04]='cross-branch reference forbidden' [N05]='nested subpackage bypasses `a`' [N06]='absolute import path forbidden'
		[N07]='canonical path escapes `app/a` subtree' [N08]='undeclared collection `ext` in subpackage'
		[N09]='manifest path escapes package root' [N10]='self-import forbidden')
	for n in N01 N02 N03 N04 N05 N06 N07 N08 N09 N10; do
		if rejects $n E0101 && grep -qF "${say[$n]}" "$WORK/$n.err" && grep -q ' --> .*:[0-9]*:[0-9]*$' "$WORK/$n.err" &&
		   grep -q '\^' "$WORK/$n.err" && grep -q '= help:' "$WORK/$n.err" && ! grep -q 'Checking\|Compiling' "$WORK/$n.err"
		then ok "$n E0101 ${say[$n]}"; else bad "$n E0101 ${say[$n]}" "$WORK/$n.err"; fi
	done
	want "N08 is rejected without the -collection flag too" "$WORK/N08root.err" rejects N08root E0101
	order() { awk '$1=="Checking"{printf "%s ", $2}' "$WORK/$1.err"; }
	want "P01 passes, bottom-up: sub, a, b, app" "$WORK/P01.err" test "$(rc P01) $(order P01)" = "0 app.a.sub app.a app.b app "
	want "P02 passes, mounted as app.a.json and app.b.json" "$WORK/P02.err" test "$(rc P02) $(order P02)" = "0 app.a.json app.a app.b.json app.b app "
	want "the compiler's own source tree obeys the rule" "$WORK/self.err" passes self
	phase1_packages
}

# new/init/add/remove/update, odin.lock pins, and store integrity, against a local git repository.
phase1_packages() {
	local up="$WORK/upstream" app="$WORK/hello" G="git -c user.name=t -c user.email=t@example.invalid -c init.defaultBranch=main"
	mkdir -p "$up" && ( cd "$up" && $G init -q . && printf 'package mathx\n\nversion :: proc() -> int {\n\treturn 1\n}\n' > mathx.odin &&
		$G add . && $G commit -qm one && $G tag v1 && sed -i.bak 's/return 1/return 2/' mathx.odin && rm mathx.odin.bak && $G commit -qam two )
	at() { ( cd "$app" && "$ODIN" "$@" ) >"$WORK/pkg.out" 2>"$WORK/pkg.err"; echo $? >"$WORK/pkg.rc"; [ "$(rc pkg)" = 0 ]; }

	run new new "$app"
	want "new scaffolds odin.toml, src/main.odin, .gitignore" "$WORK/new.err" test -f "$app/odin.toml" -a -f "$app/src/main.odin" -a -f "$app/.gitignore"
	want "a new package checks" "$WORK/pkg.err" at check
	mkdir "$WORK/initme"; ( cd "$WORK/initme" && "$ODIN" init 2>"$WORK/init.err" )
	want "init scaffolds in place" "$WORK/init.err" test -f "$WORK/initme/src/main.odin"
	want "add pkg@rev" "$WORK/pkg.err" at add "file://$up@v1" --name mathx
	local c1; c1=$(git -C "$up" rev-parse 'v1^{commit}')
	want "odin.toml and odin.lock record the pin" "$app/odin.lock" grep -q "commit = \"$c1\"" "$app/odin.lock"
	want "odin.lock has a sha-256" "$app/odin.lock" grep -Eq '^sha256 = "[0-9a-f]{64}"$' "$app/odin.lock"
	want "the lock names the tree mount" "$app/odin.lock" grep -q 'mount = "hello.mathx"' "$app/odin.lock"
	sed -i.bak 's/@v1//; s/rev = "v1"/rev = "main"/' "$app/odin.toml"; rm "$app/odin.toml.bak"
	want "update moves the pin" "$WORK/pkg.err" at update
	local c2; c2=$(git -C "$up" rev-parse main)
	want "the new pin is the branch head" "$app/odin.lock" grep -q "commit = \"$c2\"" "$app/odin.lock"
	printf 'package main\n\nimport "std:fmt"\nimport "mathx"\n\nmain :: proc() {\n\tfmt.println(mathx.version())\n}\n' > "$app/src/main.odin"
	rm -rf "$ODIN_CACHE_DIR"
	want "a cold cache is refilled from the lock" "$WORK/pkg.err" at check
	want "the git package is mounted under the root" "$WORK/pkg.err" grep -q 'hello.mathx' "$WORK/pkg.err"
	local store; store=$(echo "$ODIN_CACHE_DIR"/pkg/*)
	echo '// tampered' >> "$store/mathx.odin"
	at check
	want "modified cached sources are refused" "$WORK/pkg.err" grep -q 'error\[E0463\].*mathx' "$WORK/pkg.err"
	rm -rf "$store"
	sed -i.bak "s/^sha256 = .*/sha256 = \"$(printf '%064d' 0)\"/" "$app/odin.lock"; rm "$app/odin.lock.bak"
	at check
	want "a checksum mismatch is refused" "$WORK/pkg.err" grep -q 'checksum mismatch' "$WORK/pkg.err"
	cp "$app/odin.toml" "$WORK/before.toml"
	at add "file://$WORK/nowhere" --name ghost
	want "a failed add leaves odin.toml unchanged" "$WORK/pkg.err" cmp -s "$app/odin.toml" "$WORK/before.toml"
	sed -i.bak '/import "mathx"/d; s/mathx.version()/1/' "$app/src/main.odin"; rm "$app/src/main.odin.bak"
	at remove mathx
	want "remove edits odin.toml and drops the pin" "$WORK/pkg.err" test "$(rc pkg)$(grep -c mathx "$app/odin.toml")" = 00 -a ! -e "$app/odin.lock"
}

phase2() {
	local T=tests/phase2_diagnostics d n
	# Unit tests of the frontend and the diagnostic renderer, run by the host toolchain.
	for d in frontend frontend/diag; do
		"$HOST_ODIN" test safe_odin/src/backend/mir/sema/tree/$d -out:"$WORK/unit" -define:ODIN_TEST_LOG_LEVEL=warning >"$WORK/unit.log" 2>&1
		want "unit tests: $d ($(grep -o 'Finished [0-9]* tests' "$WORK/unit.log"))" "$WORK/unit.log" test $? = 0
	done
	for d in $T/*/; do run "snap_$(basename $d)" check --no-cache $d & done; wait
	for d in $T/*/; do
		n=$(basename $d)
		if [ -n "${UPDATE_SNAPSHOTS:-}" ]; then cp "$WORK/snap_$n.err" $d/expected.txt; fi
		diff -u $d/expected.txt "$WORK/snap_$n.err" >"$WORK/snap.diff" 2>&1
		want "snapshot $n" "$WORK/snap.diff" test $? = 0 -a "$(rc snap_$n)" = 1
	done
}

# Checks every tests/<dir>/fail/<case> against the code on its first line, and every pass/<case>.
type_cases() {
	local T=$1 d n want
	for d in $T/fail/*/ $T/pass/*/; do n=$(basename $d); run "t_$n" check --no-cache $d & done; wait
	for d in $T/fail/*/; do
		n=$(basename $d) want=$(sed -n '1s,^// expect: ,,p' $d/main.odin)
		want "$n $want" "$WORK/t_$n.err" rejects "t_$n" "$want"
	done
	for d in $T/pass/*/; do n=$(basename $d); want "$n passes" "$WORK/t_$n.err" passes "t_$n"; done
}

phase3() {
	local T=tests/phase3_types
	type_cases $T
	run mangle check --no-cache --dump-symbols $T/mangling/app
	want "mangling fixture passes" "$WORK/mangle.err" passes mangle
	local s
	for s in odin__app__main odin__app__a__parse odin__app__b__parse odin__app__a__json__parse odin__app__b__json__parse \
		odin__app__a__id__of__int__end odin__app__a__id__of__string__end; do
		want "symbol $s" "$WORK/mangle.out" grep -qx "$s" "$WORK/mangle.out"
	done
	# A generic instance belongs to its declaration but is emitted by its user: ignore exact repeats, reject clashes.
	want "all 10 procedures have distinct symbols" "$WORK/mangle.out" test "$(sort -u "$WORK/mangle.out" | wc -l)" = 10
	want "siblings are checked bottom-up" "$WORK/mangle.err" test "$(awk '$1=="Checking"{printf "%s ",$2}' "$WORK/mangle.err")" = \
		"app.a.json app.a app.b.json app.b app.a__b app "
}

phase4() {
	local T=tests/phase4_safety d n
	type_cases $T
	for d in $T/fail/M0[1-8]*/; do
		n=$(basename $d)
		# One primary and at least one secondary span under source lines.
		want "$n points at two places" "$WORK/t_$n.err" two_spans "$WORK/t_$n.err"
	done
	want "M02 names the previous iteration" "$WORK/t_M02_move_in_loop.err" grep -q "value moved in previous iteration" "$WORK/t_M02_move_in_loop.err"
	want "M03 says possibly moved in branch" "$WORK/t_M03_conditional_move.err" grep -q "possibly moved in branch" "$WORK/t_M03_conditional_move.err"
	want "M04 says partially moved struct" "$WORK/t_M04_partial_move.err" grep -q "use of partially moved struct" "$WORK/t_M04_partial_move.err"
	for d in $T/pass/S0*/; do n=$(basename $d); run "mir_$n" check --no-cache --dump-mir $d; want "$n dumps its MIR" "$WORK/mir_$n.err" passes "mir_$n"; done
	local s1="$WORK/mir_S01_sequential_inout.out" s3="$WORK/mir_S03_conditional_move.out"
	want "S01 has exactly 1 drop" "$s1" test "$(grep -c '\bdrop\b' "$s1")" = 1
	# In run(): one drop, in the block entered only when `cond` is false; the other block moves buf.
	awk '/^proc .*__run\(/{p=1} p{print} /^}/{p=0}' "$s3" >"$WORK/s3"
	local no yes
	yes=$(sed -n 's/.*goto \(bb[0-9]*\) else \(bb[0-9]*\)$/\1/p' "$WORK/s3") no=$(sed -n 's/.*goto \(bb[0-9]*\) else \(bb[0-9]*\)$/\2/p' "$WORK/s3")
	want "S03 drops buf once, only where it was not moved" "$WORK/s3" test \
		"$(grep -c 'drop(buf)' "$WORK/s3") $(mir_block "$no" "$WORK/s3" | grep -c 'drop(buf)') $(mir_block "$yes" "$WORK/s3" | grep -c 'move buf')" = "1 1 1"
}
two_spans() { grep -q '| .*\^' "$1" && grep -Eq '\|  *-+( |$)' "$1"; }
mir_block() { awk -v b="  $1:" 'index($0,"  bb")==1{p=index($0,b)==1} p{print}' "$2"; }

phase5() {
	local T="$WORK/phase5" d n mode
	[ -n "$FTLC" ] && [ -x "$FTLC" ] || { bad "ftlc is not installed; set FTLC or put it on PATH"; return; }
	cp -R tests/phase5_codegen "$T"
	# The compiler finds FTLC and nothing else: no ld, clang, cc or link.exe.
	mkdir "$WORK/bin"; ln -s "$FTLC" "$WORK/bin/ftlc"
	only_ftlc() { env -u FTLC PATH="$WORK/bin" "$ODIN" "$@"; }
	for d in "$T"/E*/; do for mode in debug release; do
		n=$(basename "$d")_$mode
		{ only_ftlc run -v --no-cache $([ $mode = release ] && echo --release) "$d" >"$WORK/$n.out" 2>"$WORK/$n.err" </dev/null; echo $? >"$WORK/$n.rc"; } &
	done; done; wait
	for d in "$T"/E*/; do
		n=$(basename "$d")
		for mode in debug release; do
			local want_rc=0; [ -f "$d/panic.txt" ] && want_rc=101
			cat "$WORK/${n}_$mode.err" >"$WORK/log"; diff "$d/expected.txt" "$WORK/${n}_$mode.out" >>"$WORK/log"
			want "$n $mode: exit code $want_rc and expected output" "$WORK/log" same_run "$d" "${n}_$mode" $want_rc
			want "$n $mode: no undefined behaviour reported" "$WORK/log" no_ub "$WORK/${n}_$mode.err"
			[ $want_rc = 0 ] || want "$n $mode: $(cat "$d/panic.txt")" "$WORK/log" grep -qxF "$(cat "$d/panic.txt")" "$WORK/${n}_$mode.err"
		done
		# E08
		want "E08 $n: debug and release agree" "$WORK/log" test "$(rc ${n}_debug)" = "$(rc ${n}_release)" -a "$(cksum <"$WORK/${n}_debug.out")" = "$(cksum <"$WORK/${n}_release.out")"
		want "$n: FTLC flags" "$WORK/log" grep -Eq "^ftlc -std=c23 -O0 -fsanitize=undefined -g .*\.c .*-o " "$WORK/${n}_debug.err"
	done
	want "release flags" "$WORK/E01_tree_release.err" grep -Eq "^ftlc -std=c23 [^ ]*E01_tree/build/release/e01_tree\.c -o " "$WORK/E01_tree_release.err"
	want "E02 both versions of math are in the program" "$T/E02_versions/build/debug/e02_versions.c" test \
		"$(grep -c '^static int64_t odin__e02_versions__[ab]__math__combine(.*;$' "$T/E02_versions/build/debug/e02_versions.c")" = 2
	# The live-allocation assertion is what makes E03 meaningful, so show that it can fail.
	want "E03 asserts __odin_live_allocs == 0 at exit" "$WORK/log" grep -q '^#define ODIN_CHECK_LEAKS 1' "$T/E03_drops/build/debug/e03_drops.c"
	run leak run --no-cache "$T/leak"
	want "a leak made in unsafe code is caught at exit" "$WORK/leak.err" test "$(rc leak) $(grep -c 'panic: 1 allocations are still live at exit' "$WORK/leak.err")" = "101 1"
	run suite test --no-cache "$T/suite"
	want "odin test runs the whole tree, one process per test" "$WORK/suite.out" test "$(rc suite) $(grep -c '\.\.\. ok$' "$WORK/suite.out") $(grep -c '\.\.\. FAILED$' "$WORK/suite.out")" = "1 3 1"
	want "odin test reports the failed assertion" "$WORK/suite.out" grep -q 'panic: assertion failed: two is not three at sub/sub.odin:11' "$WORK/suite.out"
	run release_suite test --release --no-cache "$T/suite"
	want "odin test --release agrees" "$WORK/release_suite.out" test "$(rc release_suite) $(tail -1 "$WORK/release_suite.out")" = "1 test result: FAILED. 3 passed; 1 failed"
	run hello_new new "$WORK/scaffolded"; run hello run --no-cache "$WORK/scaffolded"
	want "a new package runs" "$WORK/hello.err" test "$(rc hello) $(cat "$WORK/hello.out")" = "0 Hello, Safe Odin!"
	for d in tests/phase1_tree/P01/app tests/phase1_tree/P02/app tests/phase3_types/pass/* tests/phase4_safety/pass/*; do
		n=$(echo "$d" | tr / _); cp -R "$d" "$WORK/$n"
		run "$n" run --no-cache "$WORK/$n"
		want "$d builds and runs cleanly" "$WORK/$n.err" clean_run "$n"
	done
}
no_ub() { ! grep -q 'runtime error' "$1"; }
clean_run() { [ "$(rc "$1")" = 0 ] && no_ub "$WORK/$1.err"; }
same_run() { [ "$(rc "$2")" = "$3" ] && cmp -s "$1/expected.txt" "$WORK/$2.out"; }
