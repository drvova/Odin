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
	for n in N01 N02 N03 N04 N05 N06 N07 N08 N09 N10; do snapshot $n $T/$n/expected.txt "$n points at the right place"; done
	want "N08 is rejected without the -collection flag too" "$WORK/N08root.err" rejects N08root E0101
	order() { awk '$1=="Checking"{printf "%s ", $2}' "$WORK/$1.err"; }
	want "P01 passes, bottom-up: sub, a, b, app" "$WORK/P01.err" test "$(rc P01) $(order P01)" = "0 app.a.sub app.a app.b app "
	want "P02 passes, mounted as app.a.json and app.b.json" "$WORK/P02.err" test "$(rc P02) $(order P02)" = "0 app.a.json app.a app.b.json app.b app "
	want "the compiler's own source tree obeys the rule" "$WORK/self.err" passes self
	phase1_cases
	phase1_includes
	phase1_packages
}

# tests/phase1_tree/A*/expect: the compiler's arguments, then either `prints <output>` or the error
# code, then lines the diagnostic has to contain.
phase1_cases() {
	local T="$WORK/phase1" n args
	mkdir "$T"; cp -R tests/phase1_tree/A* "$T/"
	for n in "$T"/A*/; do
		n=$(basename "$n"); args=$(head -1 "$T/$n/expect")
		( cd "$T/$n" && "$ODIN" $args >"$WORK/$n.out" 2>"$WORK/$n.err" </dev/null; echo $? >"$WORK/$n.rc" ) &
	done; wait
	for n in "$T"/A*/; do n=$(basename "$n"); want "$n $(sed -n 2p "$T/$n/expect")" "$WORK/$n.err" as_expected "$n" "$T/$n/expect"; done
}
as_expected() {
	local first line; first=$(sed -n 2p "$2")
	case $first in
	"prints "*) [ "$(rc "$1")" = 0 ] && [ "$(cat "$WORK/$1.out")" = "${first#prints }" ];;
	*)	if [ "$first" = link ]; then [ "$(rc "$1")" = 1 ] && grep -q '^error: .* failed' "$WORK/$1.err" || return 1
		else rejects "$1" "$first" || return 1; fi
		sed 1,2d "$2" | while IFS= read -r line; do grep -qF -- "$line" "$WORK/$1.err" || exit 1; done;;
	esac
}

# A project whose git dependency `bar` depends on `baz`: whatever happens around it, baz stays pinned.
phase1_nested_pins() {
	local D="$WORK/nested" G="git -c user.name=t -c user.email=t@example.invalid -c init.defaultBranch=main" n pin
	mkdir -p "$D"
	repo() { mkdir -p "$D/$1" && ( cd "$D/$1" && { [ -d .git ] || $G init -q .; } && printf 'package %s\n%s\n' "$1" "$2" >"$1.odin" && printf '[package]\nname = "%s"\n%s\n' "$1" "$3" >odin.toml && $G add . && $G commit -qm x ); }
	repo baz 'value :: proc() -> int { return 1 }' ''
	repo foo 'value :: proc() -> int { return 3 }' ''
	repo bar 'import "baz"
value :: proc() -> int { return baz.value() }' "[dependencies]
baz = { git = \"file://$D/baz\" }"
	mkdir -p "$D/one/vendor/p"
	printf '[dependencies]\nbar = { git = "file://%s/bar" }\np = { path = "vendor/p" }\n' "$D" >"$D/one/odin.toml"
	printf '[dependencies]\nbaz = { git = "file://%s/baz" }\n' "$D" >"$D/one/vendor/p/odin.toml"
	printf 'package p\nimport "baz"\nvalue :: proc() -> int { return baz.value() }\n' >"$D/one/vendor/p/p.odin"
	printf 'package main\nimport "std:fmt"\nimport "bar"\nimport "p"\nmain :: proc() { fmt.println(bar.value(), p.value()) }\n' >"$D/uses.odin"
	cp "$D/uses.odin" "$D/one/main.odin"
	run nest run "$D/one"
	pin=$(git -C "$D/baz" rev-parse HEAD)
	want "nested dependencies are pinned" "$WORK/nest.err" test "$(cat "$WORK/nest.out")$(grep -c "$pin" "$D/one/odin.lock")" = "1 12"
	repo baz 'value :: proc() -> int { return 777 }' ''
	git -C "$D/foo" status >/dev/null
	printf 'package main\nmain :: proc() {}\n' >"$D/one/main.odin"
	run nest build "$D/one"
	( cd "$D/one" && "$ODIN" add "file://$D/foo" --name foo ) >"$WORK/nest.out" 2>"$WORK/nest.err"
	want "odin add keeps every other pin" "$WORK/nest.err" test "$(grep -c "$pin" "$D/one/odin.lock")" = 2
	cp -R "$D/one" "$D/two"; cp "$D/uses.odin" "$D/two/main.odin"
	run nest run "$D/two"
	want "pins hold in a checkout of another name" "$WORK/nest.err" test "$(cat "$WORK/nest.out")" = "1 1"
	sed 's/version = 2/version = 1/; s/^mount = "/&two./' "$D/two/odin.lock" >"$WORK/lock" && cp "$WORK/lock" "$D/two/odin.lock"
	run nest run "$D/two"
	want "a version 1 lockfile is still understood" "$WORK/nest.err" test "$(cat "$WORK/nest.out")" = "1 1"
	( cd "$D/two" && ODIN_CACHE_DIR="$WORK/hook_cache" GIT_DIR="$D/foo/.git" GIT_WORK_TREE="$D/foo" GIT_INDEX_FILE="$D/foo/.git/index" "$ODIN" run . ) >"$WORK/nest.out" 2>"$WORK/nest.err"
	want "git hooks do not misdirect the compiler's git" "$WORK/nest.err" test "$(cat "$WORK/nest.out")" = "1 1"
	( cd "$D/two" && "$ODIN" update ) >"$WORK/nest.out" 2>"$WORK/nest.err"; run nest run "$D/two"
	want "odin update moves them" "$WORK/nest.err" test "$(cat "$WORK/nest.out")" = "777 777"
	printf '[dependencies]\nbar = { git = "../bar" }\n' >"$D/two/odin.toml"; rm "$D/two/odin.lock"; printf 'package main\nimport "bar"\nmain :: proc() { x := bar.value() }\n' >"$D/two/main.odin"
	run nest check "$D/two"
	want "a relative git url is rejected" "$WORK/nest.err" rejects nest E0463
}

# However C lets one write it, a file of another package cannot be read.
phase1_includes() {
	local base="$WORK/phase1/A13_include_spellings" n=0 code text
	while IFS='|' read -r code text; do
		n=$((n+1)); cp -R "$base" "$WORK/include_$n"
		printf "$text\\nint f(void) { return N; }\\n" >"$WORK/include_$n/app/a/x.c"
		run "include_$n" run --no-cache "$WORK/include_$n/app"
		want "include spelling: $text" "$WORK/include_$n.err" rejects "include_$n" "$code"
	done <<'LINES'
E0101|const char *g = "src/*.c";\n#include "../b/secret.h"
E0101|\357\273\277#include "../b/secret.h"
E0101|/* license\n */ #include "../b/secret.h"
E0101|/**/ #include "../b/secret.h"
E0101|# /**/ include "../b/secret.h"
E0101|#include /**/ "../b/secret.h"
E0658|#define H "../b/secret.h"\n#include H
E0101|#inc\\\nlude "../b/secret.h"
E0101|#include \\\n"../b/secret.h"
E0101|#include \\  \n"../b/secret.h"
E0101|%%:include "../b/secret.h"
E0101|#include <../b/secret.h>
E0101|#include_next "../b/secret.h"
E0101|#include "../a/../b/secret.h"
E0658|#define H "../b/secret.h"\nconst unsigned char N[] = {\n#embed H\n};
E0101|const unsigned char N[] = {\n#embed "../b/secret.h"\n};
E0101|#if __has_include("../b/secret.h")\n#define N 7\n#endif
E0101|__asm__(".inc" "bin \\"../b/secret.h\\"");
LINES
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
	want "the lock names the tree mount" "$app/odin.lock" grep -q 'mount = "mathx"' "$app/odin.lock"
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
	phase1_origin
	at add "file://$WORK/nowhere" --name ghost
	want "a failed add leaves odin.toml unchanged" "$WORK/pkg.err" cmp -s "$app/odin.toml" "$WORK/before.toml"
	sed -i.bak '/import "mathx"/d; s/mathx.version()/1/' "$app/src/main.odin"; rm "$app/src/main.odin.bak"
	at remove mathx
	want "remove edits odin.toml and drops the pin" "$WORK/pkg.err" test "$(rc pkg)$(grep -c mathx "$app/odin.toml")" = 00 -a ! -e "$app/odin.lock"
}

# Branches come and go upstream.
phase1_moving_upstream() {
	local up="$WORK/moving-1.0" app="$WORK/uses_moving"
	mkdir "$up" "$app"
	( cd "$up" && $G init -q -b main . && printf 'package lib\n\nname :: proc() -> string { return "one" }\n' >lib.odin && $G add . && $G commit -qm one && $G branch rel )
	printf '[package]\nname = "app"\nversion = "0.1.0"\n' >"$app/odin.toml"
	printf 'package main\n\nimport "std:fmt"\nimport "lib"\n\nmain :: proc() { fmt.println(lib.name()) }\n' >"$app/main.odin"
	( cd "$app" && "$ODIN" add "file://$up" ) >"$WORK/log" 2>&1
	want "a source without a usable name asks for one" "$WORK/log" test $? = 1 -a "$(grep -c -- '--name' "$WORK/log")" = 1
	( cd "$app" && "$ODIN" add "file://$up" --name lib && "$ODIN" run ) >"$WORK/log" 2>&1
	want "and takes the one it is given" "$WORK/log" grep -qx one "$WORK/log"
	( cd "$up" && $G checkout -q -b trunk && $G branch -q -D main && sed -i.bak 's/one/two/' lib.odin && $G commit -qam two && $G branch -q -D rel && $G checkout -q -b rel/v1 && sed -i.bak 's/two/three/' lib.odin && $G commit -qam three && $G checkout -q trunk )
	( cd "$app" && "$ODIN" update && "$ODIN" run ) >"$WORK/log" 2>&1
	want "update follows a default branch that was renamed" "$WORK/log" grep -qx two "$WORK/log"
	sed -i.bak 's|^lib = .*|lib = { git = "file://'"$up"'", rev = "rel/v1" }|' "$app/odin.toml"
	( cd "$app" && "$ODIN" run ) >"$WORK/log" 2>&1
	want "a branch may take the place of one that its name begins with" "$WORK/log" grep -qx three "$WORK/log"
	cp "$app/odin.lock" "$WORK/whole.lock"
	sed '/^commit/d' "$WORK/whole.lock" >"$app/odin.lock"; run half_lock check "$app"
	sed 's/^commit.*/& trailing/' "$WORK/whole.lock" >"$app/odin.lock"; run odd_lock check "$app"
	want "a damaged lockfile is refused" "$WORK/half_lock.err" eval 'rejects half_lock E0002 && rejects odd_lock E0002'
	# Whoever wrote the project cannot make the compiler write elsewhere.
	rm "$app/odin.lock"; ln -s ../outside "$app/odin.lock"; run linked_lock check "$app"
	want "a lockfile that is a link is replaced, not followed" "$WORK/linked_lock.err" test "$(rc linked_lock)" = 0 -a ! -e "$WORK/outside" -a ! -L "$app/odin.lock" -a -s "$app/odin.lock"
	mkdir -p "$WORK/victim"; echo original >"$WORK/victim/c"; echo original >"$WORK/victim/exe"
	rm -rf "$app/build"; mkdir -p "$app/build/debug"; ln -s ../../../victim/c "$app/build/debug/app.c"; ln -s ../../../victim/exe "$app/build/debug/app"
	run linked_output run "$app"
	want "so are links in build/" "$WORK/linked_output.err" test "$(rc linked_output) $(cat "$WORK/linked_output.out" "$WORK/victim/c" "$WORK/victim/exe" | tr '\n' ' ')" = "0 three original original "
	rm -rf "$app/build"; ln -s ../victim "$app/build"; run linked_build build "$app"
	want "build/ itself cannot be a link" "$WORK/linked_build.err" test "$(rc linked_build) $(ls "$WORK/victim" | wc -l | tr -d ' ')" = "1 2"
	rm "$app/build"
	local i j; : >"$WORK/log"
	for i in 1 2 3 4 5; do for j in 1 2 3 4 5 6; do ( [ "$("$ODIN" run "$app" 2>"$WORK/parallel.$j")" = three ] || cat "$WORK/parallel.$j" >>"$WORK/log" ) & done; wait; done
	want "one program can be built and run many times at once" "$WORK/log" test ! -s "$WORK/log" -a "$(ls "$app/build/debug" | wc -l | tr -d ' ')" = "$(ls "$app/build/debug" | grep -vc tmp)"
	# Each level takes some of the compiler's stack.
	local d="$WORK/deep"; mkdir "$d"
	for i in $(seq 300); do printf 'package a\n\nimport "a"\n' >"$d/a.odin"; d="$d/a"; mkdir "$d"; done; printf 'package a\n' >"$d/a.odin"
	run deep check --tree-only "$WORK/deep"
	want "packages can only be nested so deep" "$WORK/deep.err" rejects deep E0658
}

# What the store knows about a commit cannot be overruled by an edited lock, whatever the cache holds.
phase1_origin() {
	local good evil name
	for name in good evil; do
		mkdir "$WORK/$name" "$WORK/uses_$name"
		( cd "$WORK/$name" && $G init -q . && printf 'package lib\n\nname :: proc() -> string { return "%s" }\n' $name >lib.odin && $G add . && $G commit -qm one )
		printf '[package]\nname = "app"\nversion = "0.1.0"\n\n[dependencies]\nlib = { git = "file://%s", rev = "main" }\n' "$WORK/$name" >"$WORK/uses_$name/odin.toml"
		printf 'package main\n\nimport "std:fmt"\nimport "lib"\n\nmain :: proc() { fmt.println(lib.name()) }\n' >"$WORK/uses_$name/main.odin"
		run uses_$name run "$WORK/uses_$name"
	done
	phase1_moving_upstream
	want "git dependencies build and run" "$WORK/uses_evil.err" test "$(cat "$WORK/uses_good.out" "$WORK/uses_evil.out" | tr '\n' ' ')" = "good evil "
	mkdir "$WORK/real_cache"; ln -s real_cache "$WORK/linked_cache"
	( cd "$WORK"; ODIN_CACHE_DIR="$WORK/linked_cache" "$ODIN" check uses_good && ODIN_CACHE_DIR=real_cache "$ODIN" check --no-cache uses_good ) >"$WORK/log" 2>&1
	want "the cache may be reached through a link or a relative path" "$WORK/log" test $? = 0
	cp "$WORK/uses_good/odin.lock" "$WORK/good.lock"
	evil=$(sed -n 's/^sha256 = "\(.*\)"/\1/p' "$WORK/uses_evil/odin.lock")
	sed -i.bak "s/^sha256 = .*/sha256 = \"$evil\"/" "$WORK/uses_good/odin.lock"
	run swapped run "$WORK/uses_good"
	want "a lock cannot pair a commit with other cached sources" "$WORK/swapped.err" grep -q 'checksum mismatch' "$WORK/swapped.err"
	cp "$WORK/good.lock" "$WORK/uses_good/odin.lock"
	printf 'package main\n\nmain :: proc() {}\n' >"$WORK/uses_good/main.odin"
	run unused check "$WORK/uses_good"
	want "a declared but unused dependency keeps its pin" "$WORK/unused.err" cmp -s "$WORK/good.lock" "$WORK/uses_good/odin.lock"
	phase1_nested_pins
}

phase2() {
	local T=tests/phase2_diagnostics d n rc
	# Unit tests of the frontend, the diagnostic renderer and the wide integers, run by the host toolchain on stage 0's source.
	cp -R "$WORK/../stage0" "$WORK/unit_src"
	cp tools/unit/frontend_test.odin "$WORK/unit_src/src/backend/mir/sema/tree/frontend/"
	cp tools/unit/diag_test.odin "$WORK/unit_src/src/backend/mir/sema/tree/frontend/diag/"
	cp tools/unit/wide_test.odin "$WORK/unit_src/src/backend/mir/sema/"
	for d in . tree/frontend tree/frontend/diag; do
		"$HOST_ODIN" test "$WORK/unit_src/src/backend/mir/sema/$d" -collection:safe="$WORK/unit_src/std" -out:"$WORK/unit" -define:ODIN_TEST_LOG_LEVEL=warning >"$WORK/unit.log" 2>&1
		rc=$?
		want "unit tests: $d ($(grep -o 'Finished [0-9]* tests*' "$WORK/unit.log"))" "$WORK/unit.log" test $rc = 0
	done
	for d in $T/*/; do run "snap_$(basename $d)" check --no-cache $d & done; wait
	for d in $T/*/; do
		n=$(basename $d)
		snapshot "snap_$n" $d/expected.txt "snapshot $n"
	done

	# 1005 errors.
	mkdir "$WORK/many"; { printf 'package main\n\nmain :: proc() {\n'; for n in $(seq 1005); do echo "	_ = missing_$n"; done; echo '}'; } >"$WORK/many/main.odin"
	run some check --no-cache "$WORK/many"; run all check --no-cache --all-errors "$WORK/many"
	want "the first 1000 errors are shown, and all of them on request; the total is right either way" "$WORK/some.err" \
		test "$(grep -c '^error\[' "$WORK/some.err") $(grep -c '^\.\.\. and 5 more$' "$WORK/some.err") $(grep -c '^error\[' "$WORK/all.err") $(cat "$WORK/some.err" "$WORK/all.err" | grep -c 'due to 1005 previous errors$')" = "1000 1 1005 2"
	printf 'package main\n\nf :: proc(x: int) -> int #no_bounds_check { return x }\n\nmain :: proc() { _ = f(#config(N, 1)) }\n' >"$WORK/many/main.odin"
	run directives check --no-cache "$WORK/many"
	want "a directive that is not supported is called by its name" "$WORK/directives.err" test "$(sed -n 's/^error\[E0658\]: \(#[a-z_]*\):.*/\1/p' "$WORK/directives.err" | sort | tr '\n' ' ')" = "#config #no_bounds_check "
}

# Checks every tests/<dir>/fail/<case> against its first line, `// expect: CODE [LINE:COLUMN]`, and
# every pass/<case>.
type_cases() {
	local T=$1 d n want
	for d in $T/fail/*/ $T/pass/*/; do n=$(basename $d); run "t_$n" check --no-cache $d & done; wait
	for d in $T/fail/*/; do
		n=$(basename $d) want=$(sed -n '1s,^// expect: ,,p' $d/main.odin)
		want "$n $want" "$WORK/t_$n.err" rejects_at "t_$n" $want
	done
	for d in $T/pass/*/; do n=$(basename $d); want "$n passes" "$WORK/t_$n.err" passes "t_$n"; done
}

rejects_at() { rejects "$1" "$2" && { [ $# = 2 ] || grep -q " --> .*main\.odin:$3\$" "$WORK/$1.err"; }; }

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
	for d in $T/fail/M*/; do n=$(basename $d); [ ! -f $d/expected.txt ] || snapshot "t_$n" $d/expected.txt "$n is explained as expected"; done
	want "M02 names the previous iteration" "$WORK/t_M02_move_in_loop.err" grep -q "value moved in previous iteration" "$WORK/t_M02_move_in_loop.err"
	want "M03 says possibly moved in branch" "$WORK/t_M03_conditional_move.err" grep -q "possibly moved in branch" "$WORK/t_M03_conditional_move.err"
	want "M04 says partially moved struct" "$WORK/t_M04_partial_move.err" grep -q "use of partially moved struct" "$WORK/t_M04_partial_move.err"
	for d in $T/pass/S*/; do n=$(basename $d); run "mir_$n" check --no-cache --dump-mir $d; want "$n dumps its MIR" "$WORK/mir_$n.err" passes "mir_$n"; done
	# Those that say so are run as well, with every compiler there is: nothing leaks, and nothing is used after it is gone.
	local cc want_out
	for d in $T/pass/S*/; do
		want_out=$(sed -n 's,^// prints: ,,p' $d/main.odin); [ -n "$want_out" ] || continue
		n=$(basename $d)
		want "$n drops each value once" "$WORK/mir_$n.out" test "$(awk '/^proc .*__run\(/{p=1} p{print} /^}/{p=0}' "$WORK/mir_$n.out" | grep -o 'drop(' | wc -l | tr -d ' ')" = "$(sed -n 's,^// drops in run: ,,p' $d/main.odin)"
		cp -R $d "$WORK/run_$n"
		for cc in ftlc clang gcc; do
			[ $cc = ftlc ] || command -v $cc >/dev/null || continue
			run "run_$n" run --no-cache --backend=$cc "$WORK/run_$n"
			want "$n runs clean with $cc" "$WORK/run_$n.err" test "$(rc "run_$n") $(cat "$WORK/run_$n.out") $(grep -c 'runtime error\|Sanitizer\|still live' "$WORK/run_$n.err")" = "0 $want_out 0"
		done
	done
	local s1="$WORK/mir_S01_sequential_inout.out" s3="$WORK/mir_S03_conditional_move.out"
	want "S01 has exactly 1 drop" "$s1" test "$(grep -c '\bdrop\b' "$s1")" = 1
	# In run(): one drop, in the block entered only when `cond` is false; the other block moves buf.
	awk '/^proc .*__run\(/{p=1} p{print} /^}/{p=0}' "$s3" >"$WORK/s3"
	local no yes
	yes=$(sed -n 's/.*goto \(bb[0-9]*\) else \(bb[0-9]*\)$/\1/p' "$WORK/s3") no=$(sed -n 's/.*goto \(bb[0-9]*\) else \(bb[0-9]*\)$/\2/p' "$WORK/s3")
	want "S03 drops buf once, only where it was not moved" "$WORK/s3" test \
		"$(grep -o 'drop(buf)' "$WORK/s3" | wc -l | tr -d ' ') $(mir_block "$no" "$WORK/s3" | grep -o 'drop(buf)' | wc -l | tr -d ' ') $(mir_block "$yes" "$WORK/s3" | grep -c 'move buf')" = "1 1 1"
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
	run layout build --no-cache "$T/layout"
	want "a struct that C lays out differently does not build" "$WORK/layout.err" test "$(rc layout) $(grep -c 'the layout of `Point` differs from its C declaration' "$WORK/layout.err")" = "1 2"
	# C is only within reach of `unsafe`: without the blocks, the same programs are rejected.
	for n in E09_struct_by_value E10_cstring E11_safe_wrapper; do
		cp -R "tests/phase5_codegen/$n" "$WORK/safe_$n"
		for d in "$WORK/safe_$n"/*.odin "$WORK/safe_$n"/*/*.odin; do [ -f "$d" ] && sed -i.bak 's/unsafe {/{/' "$d" && rm "$d.bak"; done
		run "safe_$n" check --no-cache "$WORK/safe_$n"
		want "$n needs its unsafe blocks" "$WORK/safe_$n.err" rejects "safe_$n" E0133
	done
	want "E11 keeps unsafe out of the caller" "$T/E11_safe_wrapper/main.odin" test "$(grep -c 'unsafe\|\^\|foreign' "$T/E11_safe_wrapper/main.odin")" = 0
	run suite test --no-cache "$T/suite"
	want "odin test runs the whole tree, one process per test" "$WORK/suite.out" test "$(rc suite) $(grep -c '\.\.\. ok$' "$WORK/suite.out") $(grep -c '\.\.\. FAILED$' "$WORK/suite.out")" = "1 3 1"
	want "odin test reports the failed assertion" "$WORK/suite.out" grep -q 'panic: assertion failed: two is not three at sub/sub.odin:11' "$WORK/suite.out"
	run release_suite test --release --no-cache "$T/suite"
	want "odin test --release agrees" "$WORK/release_suite.out" test "$(rc release_suite) $(tail -1 "$WORK/release_suite.out")" = "1 test result: FAILED. 3 passed; 1 failed"
	run hello_new new "$WORK/scaffolded"; run hello run --no-cache "$WORK/scaffolded"
	want "a new package runs" "$WORK/hello.err" test "$(rc hello) $(cat "$WORK/hello.out")" = "0 Hello, Safe Odin!"
	mkdir -p "$WORK/crlf"
	printf 'package main\r\n\r\nimport "core:fmt"\r\n\r\nmain :: proc() {\r\n\tfmt.print(len(`a\r\nb`), len("a\\r\\nb"))\r\n}\r\n' >"$WORK/crlf/main.odin"
	run crlf run --no-cache "$WORK/crlf"
	want "a raw string is the same whatever ends the lines of its file" "$WORK/crlf.err" test "$(rc crlf) $(cat "$WORK/crlf.out")" = "0 3 4"
	for d in "$T"/runs/*/; do for mode in debug release; do
		run "$(basename "$d")_$mode" run --no-cache $([ $mode = release ] && echo --release) -o "$d/$mode.bin" "$d" &
	done; done; wait
	for d in "$T"/runs/*/; do
		n=$(basename "$d")
		cat "$WORK/${n}_debug.err" "$WORK/${n}_release.err" >"$WORK/log"; diff "$d/expected.txt" "$WORK/${n}_debug.out" >>"$WORK/log"
		want "$n" "$WORK/log" runs_right "$d" "$n"
	done
	for d in tests/phase1_tree/P01/app tests/phase1_tree/P02/app tests/phase3_types/pass/* tests/phase4_safety/pass/*; do
		n=$(echo "$d" | tr / _); cp -R "$d" "$WORK/$n"
		run "$n" run --no-cache "$WORK/$n"
		want "$d builds and runs cleanly" "$WORK/$n.err" clean_run "$n"
	done
}
runs_right() { same_run "$1" "$2_debug" 0 && same_run "$1" "$2_release" 0 && no_ub "$WORK/$2_debug.err"; }
no_ub() { ! grep -q 'runtime error' "$1"; }
clean_run() { [ "$(rc "$1")" = 0 ] && no_ub "$WORK/$1.err"; }
same_run() { [ "$(rc "$2")" = "$3" ] && cmp -s "$1/expected.txt" "$WORK/$2.out"; }

phase6() {
	local T="$WORK/phase6" d n
	mkdir "$T"; cp -R tests/phase5_codegen/E01_tree "$T/tree"
	local -x ODIN_CACHE_DIR="$WORK/cache6"
	statuses() { awk '$1=="Compiling"||$1=="Checking"||$1=="Fresh"{printf "%s:%s ", $1=="Fresh"?"fresh":"built", $2}' "$WORK/$1.err"; }
	step() { # step <name> <description> <expected statuses> <compiler args...>
		local n=$1 what=$2 want=$3; shift 3
		run "$n" "$@"
		want "$what" "$WORK/$n.err" test "$(rc "$n") $(statuses "$n")" = "0 $want "
	}
	local R=e01_tree
	step cold "a cold build compiles every subtree" "built:$R.a.sub built:$R.a built:$R.b built:$R" run "$T/tree"
	step warm "a second build compiles nothing" "fresh:$R.a.sub fresh:$R.a fresh:$R.b fresh:$R" run "$T/tree"
	want "and behaves the same" "$WORK/warm.out" cmp -s "$WORK/cold.out" "$WORK/warm.out"
	sed -i.bak 's/BASE :: 100/BASE :: 200/' "$T/tree/a/sub/sub.odin"; rm "$T/tree/a/sub/sub.odin.bak"
	step leaf "editing a leaf rebuilds it and its ancestors, not its cousins" "built:$R.a.sub built:$R.a fresh:$R.b built:$R" run "$T/tree"
	want "the edit takes effect" "$WORK/leaf.out" grep -qx 'a: 240' "$WORK/leaf.out"
	echo '// edited' >> "$T/tree/b/b.odin"
	step sibling "editing b leaves a's subtree alone" "fresh:$R.a.sub fresh:$R.a built:$R.b built:$R" run "$T/tree"
	echo '// edited' >> "$T/tree/main.odin"
	step root "editing the root rebuilds only the root" "fresh:$R.a.sub fresh:$R.a fresh:$R.b built:$R" run "$T/tree"
	step flags "other flags are other entries" "built:$R.a.sub built:$R.a built:$R.b built:$R" run --release "$T/tree"
	step back "and do not disturb the first ones" "fresh:$R.a.sub fresh:$R.a fresh:$R.b fresh:$R" run "$T/tree"
	for d in "$ODIN_CACHE_DIR"/build/*.c23; do printf 'x' >> "$d"; done
	step damaged "damaged entries are rebuilt, not used" "built:$R.a.sub built:$R.a built:$R.b built:$R" run "$T/tree"
	step mir1 "check --dump-mir fills its own entries" "fresh:$R.a.sub fresh:$R.a fresh:$R.b fresh:$R" check --dump-mir "$T/tree"
	run mir2 check --no-cache --dump-mir "$T/tree"
	want "cached MIR equals fresh MIR" "$WORK/mir1.out" cmp -s "$WORK/mir1.out" "$WORK/mir2.out"

	# One package mounted twice is compiled once, yet keeps two sets of symbols.
	mkdir -p "$T/twin"/{a,b}; cp tests/phase5_codegen/E01_tree/odin.toml "$T/twin/"
	printf 'package main\n\nimport "std:fmt"\nimport "a"\nimport "b"\n\nmain :: proc() { fmt.println(a.run(), b.run()) }\n' > "$T/twin/main.odin"
	for n in a b; do
		printf 'package %s\n\nimport "lib"\n\nrun :: proc() -> int { return lib.pick(int(%d)) }\n' $n $(($(printf %d "'$n") - 96)) > "$T/twin/$n/$n.odin"
		mkdir "$T/twin/$n/lib"
		printf 'package lib\n\nBox :: struct { v: int }\n\npick :: proc(x: $T) -> T { b := Box{7}; assert(b.v == 7); return x }\nplain :: proc() -> int { return pick(int(3)) }\n' > "$T/twin/$n/lib/lib.odin"
	done
	step twin "a package mounted twice is compiled once" "built:$R.a.lib built:$R.a fresh:$R.b.lib built:$R.b built:$R" run "$T/twin"
	want "with both copies working" "$WORK/twin.out" test "$(cat "$WORK/twin.out")" = "1 2"
	want "under distinct symbols" "$T/twin/build/debug/$R.c" test "$(grep -c '^static int64_t odin__e01_tree__[ab]__lib__plain(void);$' "$T/twin/build/debug/$R.c")" = 2

	# So do names that are too long to be written out, wherever the package is mounted, and however long the way there is.
	cp -R tests/phase6_cache/long_twin "$T/long_twin"
	mkdir "$T/long_twin/b_with_a_name_of_its_own"; cp -R "$T/long_twin/a/lib" "$T/long_twin/b_with_a_name_of_its_own/"
	sed 's/^package a$/package b_with_a_name_of_its_own/' "$T/long_twin/a/a.odin" > "$T/long_twin/b_with_a_name_of_its_own/b.odin"
	step long_twin "a package with long names is compiled once, too" "built:long_twin.a.lib built:long_twin.a fresh:long_twin.b_with_a_name_of_its_own.lib built:long_twin.b_with_a_name_of_its_own built:long_twin" run "$T/long_twin"
	want "with both copies working" "$WORK/long_twin.out" test "$(cat "$WORK/long_twin.out")" = "2101 3102"
	cp "$T/long_twin/build/debug/long_twin.c" "$WORK/long_twin.c"; run long_fresh run --no-cache "$T/long_twin"
	want "and as they are without the cache" "$WORK/long_fresh.err" cmp -s "$WORK/long_twin.c" "$T/long_twin/build/debug/long_twin.c"

	# A dependency by path is the same wherever the package that has it is, so either can be compiled first.
	for n in flat src; do
		x=; [ $n = flat ] || x=src/
		d="$T/path_$n"; mkdir -p "$d/v/p/$x" "$d/v/p/v/q/$x" "$d/$x"
		printf '[package]\nname = "app"\nversion = "0.1.0"\n\n[dependencies]\np = { path = "v/p" }\n' > "$d/odin.toml"
		printf '[package]\nname = "p"\nversion = "0.1.0"\n\n[dependencies]\nq = { path = "v/q" }\n' > "$d/v/p/odin.toml"
		printf '[package]\nname = "q"\nversion = "0.1.0"\n' > "$d/v/p/v/q/odin.toml"
		printf 'package q\n\nat :: proc(x: []$T, i: int) -> T { return x[i] }\n\nfirst :: proc() -> int { return at([]int{1, 2}, 0) }\n' > "$d/v/p/v/q/${x}q.odin"
		printf 'package main\n\nimport "q"\n\nsum :: proc() -> int { return q.first() + q.at([]int{3, 4}, 1) }\n\nmain :: proc() { _ = q.at([]int{sum()}, 1) }\n' > "$d/v/p/${x}p.odin"
		printf 'package main\n\nimport "std:fmt"\nimport "p"\n\nmain :: proc() { fmt.println(p.sum()) }\n' > "$d/${x}main.odin"
		for m in p_first app_first; do
			if [ $m = p_first ]; then set -- "$d/v/p" "$d"; else set -- "$d" "$d/v/p"; fi
			ODIN_CACHE_DIR="$WORK/cache_path_${n}_$m" run path1 run "$1"
			ODIN_CACHE_DIR="$WORK/cache_path_${n}_$m" run path2 run "$2"
			cat "$d"/build/debug/*.c "$d"/v/p/build/debug/*.c > "$WORK/path_cached.c"; cat "$WORK/path1.out" "$WORK/path2.out" > "$WORK/path_cached.out"
			run path3 run --no-cache "$d"; run path4 run --no-cache "$d/v/p"
			cat "$d"/build/debug/*.c "$d"/v/p/build/debug/*.c > "$WORK/path_fresh.c"
			want "a dependency by path, $n, $m: as without the cache" "$WORK/path2.err" cmp -s "$WORK/path_cached.c" "$WORK/path_fresh.c"
			want "and it runs" "$WORK/path3.err" test "$(cat "$WORK/path_cached.out") $(grep -c "index 1, length 1 at v/q/${x}q.odin\|index 1, length 1 at ${x}p.odin" "$WORK/path4.err")" = "5 1"
		done
	done

	# Errors are never cached.
	cp -R tests/phase4_safety/fail/M01_use_after_move "$T/bad"
	run bad1 check "$T/bad"; run bad2 check "$T/bad"
	want "a rejected package is rejected again" "$WORK/bad2.err" rejects bad2 E0382

	cp -R tests/phase6_cache/twice "$T/twice"
	run twice1 check "$T/twice"; run twice2 check "$T/twice"; run twice3 run "$T/twice"
	want "nor is one that is mounted twice, whose errors are only shown once" "$WORK/twice2.err" rejects twice2 E0382
	want "so it cannot be run" "$WORK/twice3.err" rejects twice3 E0382
	sed 's/b := a/b := nope/' "$T/twice/v/q/q.odin" > "$WORK/q.odin"; cp "$WORK/q.odin" "$T/twice/v/q/q.odin"; run twice4 check --no-cache "$T/twice"
	want "and no worse than that with an undeclared name" "$WORK/twice4.err" rejects twice4 E0425

	# Packages further down may be called as the way to this one is.
	cp -R tests/phase6_cache/own_name "$T/own_name"
	run own1 run "$T/own_name/v/app"; run own2 run "$T/own_name"
	want "a package that has its own place in the name of another is cached" "$WORK/own2.err" test "$(rc own1) $(rc own2) $(cat "$WORK/own2.out") $(grep -c 'Fresh big.app$' "$WORK/own2.err")" = "0 0 12 1 1"

	# From cached fragments, every program comes out byte for byte the same.
	for d in tests/phase5_codegen/E*/; do
		n=$(basename "$d"); cp -R "$d" "$T/$n"
		( run "x0_$n" build --no-cache "$T/$n"; mv "$T/$n/build" "$T/$n.fresh"; run "x1_$n" build "$T/$n"; rm -r "$T/$n/build"; run "x2_$n" build "$T/$n" ) &
	done; wait
	for d in tests/phase5_codegen/E*/; do
		n=$(basename "$d")
		for c in "$T/$n.fresh/debug"/*.c; do cmp "$c" "$T/$n/build/debug/$(basename "$c")"; done >"$WORK/log" 2>&1
		want "$n: cached and uncached C are identical" "$WORK/log" test ! -s "$WORK/log" -a "$(statuses "x2_$n" | grep -c built)" = 0
	done

	# `std:` is packages like any other. Each is complete without the others, asks the compiler for nothing but C's
	# types, and stays out of what it is handed: its sources travel in the compiler and are compared before each use.
	local L=safe_odin/src/library
	for d in $L/*/; do
		n=$(basename "$d")
		run "lib_$n" check --no-cache "$d"
		want "std:$n is safe on its own" "$WORK/lib_$n.err" passes "lib_$n"
		grep -hE '^import ' "$d"/*.odin | grep -v '^import "std:c"$' >"$WORK/log"
		want "std:$n imports nothing but C types" "$WORK/log" test ! -s "$WORK/log"
	done
	cp -R $L/mem "$T/greedy"; sed 's/^import "std:c"$/&\nimport "std:strings"/' $L/mem/mem.odin >"$T/greedy/mem.odin"
	run greedy check --no-cache "$T/greedy"
	want "a program may import std:strings where std:mem may not" "$WORK/greedy.err" passes greedy
	mkdir "$T/other"; cp -R safe_odin/src "$T/other/src"; cp "$T/greedy/mem.odin" "$T/other/src/library/mem/mem.odin"
	cp safe_odin/odin.toml "$T/other/"; run other build --no-cache -o "$T/other/odin" "$T/other"
	printf 'package main\n\nimport "std:mem"\n\nmain :: proc() { mem.hash(nil) }\n' >"$T/other/main.odin"; mkdir "$T/uses_mem"; mv "$T/other/main.odin" "$T/uses_mem/"
	( ODIN="$T/other/odin"; run sibling check --no-cache "$T/uses_mem" )
	want "std: packages cannot see one another" "$WORK/sibling.err" rejects sibling E0101
	run unpacked check "$T/uses_mem"
	local unpacked; unpacked=$(ls -d "$ODIN_CACHE_DIR"/std/mem-* | while read -r d; do cmp -s "$d/mem.odin" $L/mem/mem.odin && echo "$d"; done)
	echo 'hash :: proc() {}' >>"$unpacked/mem.odin"
	run repaired check --no-cache "$T/uses_mem"
	want "a changed std: file is put right before it is used" "$WORK/repaired.err" passes repaired
	want "and holds what the compiler was built with" "$WORK/repaired.err" cmp "$unpacked/mem.odin" $L/mem/mem.odin
	echo 'package mem' >"$unpacked/extra.odin"
	run foreign_file check --no-cache "$T/uses_mem"
	want "a file that does not belong into std: is not compiled" "$WORK/foreign_file.err" rejects foreign_file E0463

	rm "$unpacked/extra.odin"
	# Several compilers may need the same packages for the first time at once.
	run many check --no-cache tests/phase5_codegen/E22_files
	local r k; : >"$WORK/crowd"
	for r in $(seq 25); do
		for k in 1 2 3 4; do ODIN_CACHE_DIR="$T/crowd/$r" "$ODIN" check --no-cache tests/phase5_codegen/E22_files >/dev/null 2>"$WORK/crowd.$k" || { echo "exit code $?"; cat "$WORK/crowd.$k"; } >>"$WORK/crowd" & done; wait
	done
	want "100 first uses of std:, four at a time" "$WORK/crowd" test "$(rc many)" = 0 -a ! -s "$WORK/crowd"
	# No name of a program's own can meet the symbols of std:.
	mkdir "$T/std:strings"; printf 'package main\n\nimport "std:fmt"\nimport "std:strings"\n\nindex :: proc(s, what: string) -> int { return -7 }\n\nmain :: proc() { fmt.println(strings.index("abc", "c"), index("abc", "c")) }\n' >"$T/std:strings/main.odin"
	run namesake run --no-cache "$T/std:strings"
	want "a program may be called std:strings" "$WORK/namesake.err" test "$(cat "$WORK/namesake.out")" = "2 -7"

	# The compiler is a Safe Odin program like any other. tools/bootstrap.sh has built the stages; what
	# it found is looked at once more here, for the compiler under test and so that it cannot be vacuous.
	run own check --no-cache safe_odin
	want "self-host errors: $(grep -c '^error' "$WORK/own.err"), and none are allowed" "$WORK/own.err" passes own
	run own_tree check --tree-only safe_odin
	want "every package of the compiler was checked" "$WORK/own.err" test \
		"$(awk '$1=="Resolved"{print $2}' "$WORK/own_tree.err" | sort)" = "$(awk '$1=="Checking"{print $2}' "$WORK/own.err" | sort)" -a "$(grep -c '^ *Checking odin' "$WORK/own.err")" -ge 10
	local up; up=$(dirname "$WORK")
	want "stage 0 accepted the same source" "$up/check.log" test "$(grep -c '^error' "$up/check.log") $(grep -c '^ *Checking odin' "$up/check.log")" = "0 $(grep -c '^ *Checking odin' "$WORK/own.err")"
	for n in 2 3; do want "odin$((n-1)) emits the C23 that odin$((n-2)) does, to the byte" "$up/build$n.log" diff -rq "$up/c1" "$up/c$n"; done
	want "which is that of the whole compiler" /dev/null test "$(grep -c '^static .*odin__odin__backend.*{$' "$up/c3/odin.c")" -gt 500
	want "odin2 and odin3 are the same executable, and odin2 is the compiler under test" /dev/null eval 'cmp "$up/odin2" "$up/odin3" && cmp "$up/odin2" "$ODIN"'
	grep -rnE '(^|[^_`[:alnum:]])unsafe *\{|^import .*"(core|base|vendor):|^foreign ' safe_odin/src --include='*.odin' | grep -v '^safe_odin/src/library/' >"$WORK/log"
	want "the compiler needs no unsafe block and nothing of core:" "$WORK/log" test ! -s "$WORK/log" -a -n "$(grep -rlE 'unsafe *\{' $L)"
	mkdir "$T/own"; cp -R safe_odin/src safe_odin/odin.toml "$T/own/"
	for n in driver backend/backend_ cache/cache pkgman/pkgman_ backend/mir/mir backend/mir/sema/types backend/mir/sema/tree/tree backend/mir/sema/tree/frontend/parser \
		backend/mir/sema/tree/frontend/diag/diag backend/mir/sema/tree/frontend/syntax/syntax; do
		case $n in *_) n=${n%/*}/$(ls "safe_odin/src/${n%/*}" | grep '\.odin$' | head -1); n=${n%.odin};; esac
		printf '\nbroken :: proc() -> int {\n\ta := make([dynamic]int, 1)\n\tb := a\n\treturn len(a) + len(b)\n}\n' >>"$T/own/src/$n.odin"
	done
	run own_broken check --no-cache "$T/own"
	want "a mistake in any of the compiler's packages is noticed" "$WORK/own_broken.err" test "$(rc own_broken) $(grep -c '^error\[E0382' "$WORK/own_broken.err")" = "1 10"
	for d in $L/*/*; do grep -qF "#load(\"${d#safe_odin/src/}\", string)" safe_odin/src/library.odin || echo "$d"; done >"$WORK/log"
	want "every source of std: travels in the compiler" "$WORK/log" test ! -s "$WORK/log"

	run clean cache clean
	want "cache clean removes the entries" "$WORK/clean.err" test ! -d "$ODIN_CACHE_DIR/build"
}

# Backend parity: every program of phase 5, built from the same C23 by FTLC and by each other C
# compiler around, does the same. Debug builds run under the address and undefined behaviour
# sanitizers, whose reports would show up on stderr and in the exit code.
phase7() {
	local T="$WORK/phase7" d n cc mode ccs="" t
	for cc in clang gcc; do command -v $cc >/dev/null && ccs="$ccs $cc"; done
	want "there is a C compiler besides FTLC:$ccs" /dev/null test -n "$ccs"
	cp -R tests/phase5_codegen "$T"
	run warm build "$T/E01_tree"; run shared build -v --backend=cc "$T/E01_tree"
	want "backends share the cached C23" "$WORK/shared.err" test "$(rc shared) $(grep -c Fresh "$WORK/shared.err") $(grep -c Compiling "$WORK/shared.err")" = "0 $(grep -c Compiling "$WORK/warm.err") 0"
	# The compiler itself is the largest program there is: as built by another C compiler, with every check there is.
	mkdir "$WORK/own"; cp -R safe_odin/src safe_odin/odin.toml "$WORK/own/"
	for cc in $ccs; do
		cp -R "$WORK/own" "$WORK/own_$cc"
		{ run "own_$cc" build --no-cache --backend=$cc -o "$WORK/odin_$cc" "$WORK/own_$cc"; ( ODIN="$WORK/odin_$cc"; run "by_$cc" check --no-cache "$WORK/own" ); } &
	done
	for d in "$T"/E*/ "$T"/runs/*/; do
		n=$(basename "$d"); d=${d%/}
		pool parity "$d" "$n" ftlc debug; pool parity "$d" "$n" ftlc release
		for cc in $ccs; do
			# The small programs in runs/ meet each compiler once.
			case "$d/$cc" in */runs/*/gcc) ;; *) pool parity "$d" "$n" $cc debug;; esac
			case "$d/$cc" in */runs/*/clang) ;; *) pool parity "$d" "$n" $cc release;; esac
		done
	done; wait
	for d in tests/phase5_codegen/E* tests/phase5_codegen/runs/*; do n=$(basename "$d"); for cc in $ccs; do for mode in debug release; do
		[ -e "$WORK/${n}_${cc}_$mode.rc" ] || continue
		want "$n: $cc $mode does what ftlc does" "$WORK/${n}_${cc}_$mode.err" agree "${n}_ftlc_$mode" "${n}_${cc}_$mode"
	done; done; done
	for cc in $ccs; do want "a compiler built by $cc with its sanitizers accepts the compiler" "$WORK/by_$cc.err" test "$(rc "own_$cc") $(rc "by_$cc") $(grep -c 'Checking' "$WORK/by_$cc.err")" = "0 0 $(awk '$1=="Checking"' "$WORK/../check.log" | wc -l | tr -d ' ')" -a "$(cat "$WORK/own_$cc.err" "$WORK/by_$cc.err" | grep -c 'runtime error\|Sanitizer')" = 0; done
	# What the driver does when the machine is not as well equipped.
	mkdir "$WORK/none" "$WORK/weak"
	( PATH="$WORK/none"; unset CC FTLC; run no_ftlc build --backend=ftlc "$T/E01_tree"; run no_cc build --backend=cc "$T/E01_tree"; run no_clang build --backend=clang "$T/E01_tree" ) 2>/dev/null
	want "without ftlc, the error names the alternative" "$WORK/no_ftlc.err" grep -q 'could not run `ftlc`.*`--backend=cc`' "$WORK/no_ftlc.err"
	want "without a C compiler, the error says so" "$WORK/no_cc.err" grep -q 'found no C compiler' "$WORK/no_cc.err"
	want "a missing compiler is named" "$WORK/no_clang.err" grep -q 'could not run `clang`' "$WORK/no_clang.err"
	printf '#!/bin/sh\ncase "$*" in *address*) echo "no asan" >&2; exit 1;; esac\nexec %s "$@"\n' "$(command -v ${ccs##* })" >"$WORK/weak/cc"; chmod +x "$WORK/weak/cc"
	CC="$WORK/weak/cc -DUNUSED" run weak run -v --backend=cc "$T/E01_tree"
	want "a compiler without ASan is still used, with a warning" "$WORK/weak.err" test "$(rc weak) $(grep -c '^warning: .*undefined behaviour sanitizer only' "$WORK/weak.err")" = "0 1"
	run bogus build --backend=llvm "$T/E01_tree"
	want "an unknown backend is an error" "$WORK/bogus.err" grep -q 'unknown backend `llvm`' "$WORK/bogus.err"
	# The compiler itself is one source for every OS; it picks `cc` where FTLC does not run.
	for t in darwin_arm64 windows_amd64 linux_arm64; do
		"$HOST_ODIN" check "$WORK/../stage0/src" -collection:safe="$WORK/../stage0/std" -target:$t -vet >"$WORK/$t.log" 2>&1
		want "the compiler type-checks for $t" "$WORK/$t.log" test $? = 0
	done
}
# Each backend builds a copy of its own: they would write the same generated files.
parity() {
	mkdir -p "$1.$3"; cp -R "$1" "$1.$3/$4"
	run "$2_$3_$4" run --backend=$3 $([ $4 = release ] && echo --release) "$1.$3/$4"
}

# A seeded smoke fuzz: small mutations of the programs above. The compiler must survive all of them,
# and every one it accepts is built by Clang or GCC and run under ASan and UBSan.
phase8() {
	local cc rc count=500 seed=1 begin=$SECONDS corpus="tests/phase2_diagnostics tests/phase3_types tests/phase4_safety tests/phase5_codegen"
	[ -z "$EXTENDED_FUZZ" ] || { count=$EXTENDED_FUZZ; seed=2; }
	cc=$(command -v clang >/dev/null && echo clang || echo gcc)
	"$HOST_ODIN" build tools/fuzz -out:"$WORK/fuzz" -vet -o:minimal >"$WORK/fuzz.log" 2>&1
	want "the fuzzer builds" "$WORK/fuzz.log" test $? = 0
	"$WORK/fuzz" --odin="$ODIN" --cc=$cc --work="$WORK/mutants" --seed=$seed --count=$count $corpus >"$WORK/fuzz.log" 2>&1
	rc=$?
	want "$(tail -1 "$WORK/fuzz.log")" "$WORK/fuzz.log" test $rc = 0
	want "the run is not vacuous" "$WORK/fuzz.log" test "$(sed -n 's/.*(\([0-9]*\) ran to the end.*/\1/p' "$WORK/fuzz.log")" -ge $((count/25))
	[ -n "$EXTENDED_FUZZ" ] || want "within 30 seconds" /dev/null test $((SECONDS-begin)) -le 30
	# It has to notice when something is wrong.
	printf '#!/bin/sh\nkill -SEGV $$\n' >"$WORK/crashes"
	printf '#!/bin/sh\n[ "$1" = build ] || exit 1\nprintf "#!/bin/sh\\necho runtime error: x >&2\\n" >"$5"; chmod +x "$5"\n' >"$WORK/miscompiles"
	chmod +x "$WORK/crashes" "$WORK/miscompiles"
	for n in crashes miscompiles; do
		"$WORK/fuzz" --odin="$WORK/$n" --work="$WORK/mutants" --count=5 $corpus >"$WORK/$n.log" 2>&1
		want "a compiler that $n is caught" "$WORK/$n.log" test "$? $(tail -1 "$WORK/$n.log" | grep -c ' 5 bad$')" = "1 1"
	done
}
agree() {
	[ "$(rc $1)" = "$(rc $2)" ] && cmp -s "$WORK/$1.out" "$WORK/$2.out" && ! grep -q 'runtime error\|Sanitizer' "$WORK/$2.err" &&
		[ "$(grep '^panic' "$WORK/$1.err")" = "$(grep '^panic' "$WORK/$2.err")" ]
}
# Runs a job in the background, as many at a time as there are processors.
pool() {
	while [ "$(jobs -rp | wc -l)" -ge "$(getconf _NPROCESSORS_ONLN)" ]; do wait -n 2>/dev/null || sleep 0.05; done
	"$@" &
}
