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
		grep -q -e '`$' -e '/\*' "$d" || { n=$(echo "$d" | tr / _); sed 's/^[[:blank:]]*//; s/  *\([:=]\)/ \1/' "$d" >"$T/flat/$n"; cp "$d" "$T/flat/$n.want"; }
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

	# Line breaks that are none, and a long run of comments.
	mkdir "$T/joined"
	printf 'package main\nimport "std:fmt"\nmain :: proc() {\n\tx := 1; /* a\n\tb */ fmt.println(x)\n}\n' >"$T/joined/a.odin"
	printf 'package main\nf :: proc() {\n\tx := 1; \\\n\tx += 1; // c\n\tx += 1; /* d */ \\\n x += 1\n}\n' >"$T/joined/b.odin"
	printf 'package main\nX :: 1\n\\\nY :: 2 \\\n' >"$T/joined/c.odin"
	{ printf 'package main\ng :: proc() {\n'; for n in 1 2 3 4 5 6 7 8 9 10; do printf '// a\n// b\n'; done; printf 'switch 1 {\n// one\n// two\ncase 1:\n}\n}\n'; } >"$T/joined/e.odin"
	run joined1 fmt "$T/joined"; run joined2 fmt --check "$T/joined"
	want "a \\ or a comment between two lines changes neither the program nor the result" "$WORK/joined1.err" test "$(rc joined1)$(rc joined2) $(grep -c -e '^	// one$' -e '^	case 1:$' "$T/joined/e.odin")" = "00 2"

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
	mkdir -p "$T/dots../src"; printf '[package]\n' >"$T/dots../odin.toml"; ( cd "$T/dots.." && ln -s ../outside/dir ld ); ( cd "$T/project" && ln -s ../outside/dir ld )
	( cd "$T/project/src" && "$ODIN" fmt ../ld/a.odin; cd .. && "$ODIN" fmt ./src/../ld/a.odin; cd .. && "$ODIN" fmt dots../ld/a.odin; "$ODIN" fmt dots../ld ) >"$WORK/log" 2>&1
	want "or behind a .. or a name that ends like it" "$WORK/log" test "$(grep -c 'leads out of the project' "$WORK/log")" = 4
	mkdir -p "$T/nested/in" "$T/nested/next"; printf '[package]\n' >"$T/nested/odin.toml"; cp "$T/nested/odin.toml" "$T/nested/in/"; printf 'package a\nx::1\n' >"$T/nested/next/a.odin"; ( cd "$T/nested/in" && ln -s ../next ld )
	run fmt_nested fmt "$T/nested/in/ld/a.odin"; want "a link inside of the outermost project is fine, however it is named" "$WORK/fmt_nested.err" test "$(rc fmt_nested) $(sed -n 2p "$T/nested/next/a.odin")" = "0 x :: 1"
	want "nothing outside was touched" /dev/null test "$(cat "$T/outside/file.odin" "$T/outside/dir/a.odin" | grep -c 'x::1')" = 2
	want "nor in build/, while the file inside was formatted and its link still is one" /dev/null test "$(sed -n 2p "$T/project/src/in.odin")|$(sed -n 2p "$T/project/build/x/made.odin")" = "x :: 1|x::1" -a -h "$T/project/src/same.odin"
	case $(uname -s) in MINGW*|MSYS*|CYGWIN*) ;; *)
		printf 'package a\nx::1\n' >"$T/run.odin"; chmod 750 "$T/run.odin"; run fmt_mode fmt "$T/run.odin"
		want "a file keeps its permissions" /dev/null test "$(ls -l "$T/run.odin" | cut -c1-10) $(sed -n 2p "$T/run.odin")" = "-rwxr-x--- x :: 1"
		if [ "$(id -u)" = 0 ]; then
			printf 'package a\nx::1\n' >"$T/run.odin"; chown 12:34 "$T/run.odin"; run fmt_owner fmt "$T/run.odin"
			want "and its owner, when root formats it" /dev/null test "$(ls -ln "$T/run.odin" | awk '{ print $3, $4 }') $(sed -n 2p "$T/run.odin")" = "12 34 x :: 1"
		fi;;
	esac
}

# Packages from a registry: `odin search`, `add`, `publish`, and what a registry must not be able to do.
phase10() {
	local T="$WORK/phase10" U U2 n k v server other python forged
	mkdir "$T" "$T/srv"
	mkdir "$T/units"; cp tests/phase10_registry/units/main.odin "$T/units/"; cp -R safe_odin/src/pkgman/json safe_odin/src/pkgman/semver safe_odin/src/pkgman/tar "$T/units/"
	run reg_units run ${BACKEND:+--backend=$BACKEND} "$T/units"
	want "versions, JSON and archives are read and written as they should be" "$WORK/reg_units.out" test "$(tr -d '\r' <"$WORK/reg_units.out")" = done

	for python in python3 python; do "$python" -c 'import sys; sys.exit(sys.version_info < (3, 7))' 2>/dev/null && break; done
	export NO_PROXY=127.0.0.1 no_proxy=127.0.0.1; unset ODIN_REGISTRY ODIN_REGISTRY_TOKEN
	"$python" tools/registry.py "$T/srv" >"$T/url" 2>"$T/server.err" & server=$!
	for n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do [ -s "$T/url" ] && break; sleep 0.5; done
	U=$(tr -d '\r\n' <"$T/url")
	want "a registry runs on this machine" "$T/server.err" test -n "$U"
	forge() { "$python" tests/phase10_registry/forge.py "$T/srv" "$@"; }
	# at <directory> <name> <args...>: run, in a directory below $T.
	at() { local d=$1 n=$2; shift 2; ( cd "$T/$d" && "$ODIN" "$@" >"$WORK/$n.out" 2>"$WORK/$n.err" </dev/null; echo $? >"$WORK/$n.rc" ); }
	# package <directory> <name> <version> [more of the manifest]
	package() { mkdir -p "$T/$1"; printf '[package]\nname = "%s"\nversion = "%s"\ndescription = "Tests \\"%s\\""\nlicense = "MIT"\n%b' "$2" "$3" "$2" "${4:-}" >"$T/$1/odin.toml"; }
	app() { mkdir -p "$T/$1"; printf '[package]\nname = "app"\nversion = "0.1.0"\n%b' "${2:-}" >"$T/$1/odin.toml"; printf 'package main\nimport "std:fmt"\nimport "%s"\nmain :: proc() { fmt.println(%s.value()) }\n' "${3:-mathx}" "${3:-mathx}" >"$T/$1/main.odin"; }
	fails() { [ "$(rc "$1")" = 1 ] && grep -Eq "$2" "$WORK/$1.err"; }
	text() { tr -d '\r' <"$WORK/$1.out"; }

	# publish
	package mathx mathx 1.0.0; printf 'package mathx\nimport "inner"\nvalue :: proc() -> int { return 1 + inner.zero() }\n' >"$T/mathx/mathx.odin"
	mkdir "$T/mathx/inner" "$T/mathx/.hidden" "$T/mathx/build"; printf 'package inner\nzero :: proc() -> int { return 0 }\n' >"$T/mathx/inner/inner.odin"; echo x >"$T/mathx/.hidden/x"; echo x >"$T/mathx/build/x"
	mkdir "$T/other"; cp -R "$T/mathx" "$T/other/copy"; touch -t 200001010000 "$T/other/copy/mathx.odin"; chmod 700 "$T/other/copy/mathx.odin"
	at mathx pub1 publish --dry-run; at other/copy pub2 publish --dry-run
	want "publish --dry-run packs the sources and nothing else, and sends nothing" "$WORK/pub1.out" test "$(rc pub1) $(text pub1 | sed 's/.*  //' | tr '\n' ' ')" = "0 mathx-1.0.0.tar mathx-1.0.0/inner/inner.odin mathx-1.0.0/mathx.odin mathx-1.0.0/odin.toml " -a ! -e "$T/srv/log"
	want "the archive is the same, whenever and wherever it is made" /dev/null cmp "$T/mathx/build/package/mathx-1.0.0.tar" "$T/other/copy/build/package/mathx-1.0.0.tar"
	want "its manifest has the right checksums" "$WORK/pub1.out" "$python" -c 'import hashlib,sys,tarfile
t=tarfile.open(sys.argv[1]); w=[x.split() for x in open(sys.argv[1]+".sha256")]
h=lambda b: hashlib.sha256(b).hexdigest()
assert w[0][0]==h(open(sys.argv[1],"rb").read()) and [[h(t.extractfile(n).read()),n] for n in t.getnames()]==w[1:]' "$T/mathx/build/package/mathx-1.0.0.tar"
	at mathx pub3 publish --registry "$U"; at mathx pub4 publish --registry "$U"
	want "publish" "$WORK/pub3.err" test "$(rc pub3)" = 0 -a -s "$T/srv/index/ma/th/mathx"
	want "what the registry has against it is shown" "$WORK/pub4.err" fails pub4 'answered: mathx 1.0.0 is already published'
	for v in 1.1.0 2.0.0; do
		printf 'package mathx\nvalue :: proc() -> int { return %s }\n' "$(echo $v | tr -d .)" >"$T/mathx/mathx.odin"; package mathx mathx $v; at mathx pub_$v publish --registry "$U"
	done
	refused() { at "bad_$1" "bad_$1" publish --dry-run; want "publish refuses $2" "$WORK/bad_$1.err" fails "bad_$1" "$3"; }
	odd() { package "bad_$1" "bad_$1" "${2:-1.0.0}" "${3:-}"; printf 'package bad_%s\nx :: 1\n' "$1" >"$T/bad_$1/a.odin"; }
	odd license; grep -v ^license "$T/bad_license/odin.toml" >"$T/x"; cp "$T/x" "$T/bad_license/odin.toml"; refused license "a package without a license" 'needs a `license`'
	odd version 1.0; refused version "what is no semantic version" 'not a semantic version'
	odd git 1.0.0 '[dependencies]\nx = { git = "https://example.com/x" }\n'; refused git "a dependency on git" 'comes from git'
	odd upward; mkdir "$T/bad_upward/sub"; printf 'package sub\nimport "../../secrets"\n' >"$T/bad_upward/sub/a.odin"; refused upward "an import that leads upwards, though nobody imports the package it is in" 'E0101'
	odd sibling; mkdir "$T/bad_sibling/one" "$T/bad_sibling/two"; printf 'package one\nimport "../two"\n' >"$T/bad_sibling/one/a.odin"; printf 'package two\n' >"$T/bad_sibling/two/a.odin"; printf 'package bad_sibling\nimport "one"\n' >"$T/bad_sibling/a.odin"; refused sibling "an import of a sibling" 'E0101'
	odd path 1.0.0 '[dependencies]\nx = { path = "../secrets" }\n'; mkdir "$T/secrets"; printf 'package secrets\nx :: 1\n' >"$T/secrets/a.odin"; refused path "a path out of the package" 'E0101'
	odd broken; printf 'package bad_broken\nf :: proc() -> int { return "" }\n' >"$T/bad_broken/a.odin"; refused broken "what does not compile" 'E0308'
	odd link; ( cd "$T/bad_link" && ln -s ../secrets/a.odin b.odin ); refused link "links" 'is a link|E0101'
	odd needs; mkdir "$T/bad_needs/.gen"; printf 'package bad_needs\nimport ".gen"\n' >"$T/bad_needs/a.odin"; refused needs "sources that are not in the archive" 'error'

	odd nested_git; mkdir "$T/bad_nested_git/in"; printf '[package]\nname = "in"\n[dependencies]\nx = { git = "%s" }\n' "$T" >"$T/bad_nested_git/in/odin.toml"; printf 'package in_\n' >"$T/bad_nested_git/in/a.odin"; refused nested_git "a dependency on git in a package inside" 'in/odin.toml comes from git'
	odd header; mkdir "$T/bad_header/build"; echo 'int k(void) { return 7; }' >"$T/bad_header/build/gen.h"; printf '#include "build/gen.h"\nint v(void) { return k(); }\n' >"$T/bad_header/v.c"
	printf 'package bad_header\nimport "std:c"\nforeign import lib "v.c"\nforeign lib { v :: proc() -> c.int --- }\n' >"$T/bad_header/a.odin"; refused header "C sources that include what is not packed" 'uses a file that is not in the archive'
	k=0; for n in 'S(.incbin "/etc/passwd")' '".inc\142in \"/etc/passwd\""' '".\x69ncbin \"/etc/passwd\""' '".inc" "lude \"/etc/passwd\""' 'S(.include "/etc/passwd")' '".incbin \\"../x\\""' '".INCBIN \"/etc/passwd\""' '"nop; .Include \"/etc/passwd\""' 'S(.incbin PATH)'; do
		k=$((k+1)); odd asm$k; printf 'package bad_asm\nforeign import lib "v.c"\n' >"$T/bad_asm$k/a.odin"; printf '%s\n' '#define S_(x) #x' '#define S(x) S_(x)' "__asm__($n);" 'struct a { int include; }; int f(struct a a) { return a.include; }' >"$T/bad_asm$k/v.c"
		at bad_asm$k asm$k publish --dry-run; fails asm$k 'inline assembly in package .bad_asm.* reads a file' || { echo "$n"; cat "$WORK/asm$k.err"; }
	done >"$WORK/log" 2>&1
	want "assembly in C sources cannot read files, however it spells that" "$WORK/log" test ! -s "$WORK/log"
	package words words 1.0.0; printf 'package words\nforeign import lib "v.c"\n' >"$T/words/a.odin"
	printf 'const char *u = "see cfg.includes, a.include_dirs, a.include and .incbins" ".included"; struct s { int incbin, include; };\nint f(struct s x) { struct s y = {.incbin = 1, .include = 2}; return x.incbin + y.include; }\n' >"$T/words/v.c"
	at words words1 publish --dry-run; want "but C may use these words for something else" "$WORK/words1.err" test "$(rc words1)" = 0
	package built built 1.0.0; printf 'package built\nx :: 1\n' >"$T/built/a.odin"; mkdir -p "$T/built/tool" "$T/built/build"; printf 'package main\nmain :: proc() { }\n' >"$T/built/tool/a.odin"; printf 'package build\ny :: 1\n' >"$T/built/build/b.odin"
	at built built1 publish --dry-run; at built built2 build ${BACKEND:+--backend=$BACKEND} tool; at built built3 publish --dry-run
	want "what was built is not packed, also below a package without a manifest, but a package called build is" "$WORK/built3.out" test "$(rc built1)$(rc built2)$(rc built3) $(text built1 | wc -l | tr -d ' ')" = "000 5" -a -z "$(cmp "$WORK/built1.out" "$WORK/built3.out" 2>&1)"

	# search and add
	at mathx find1 search tests --registry "$U"; at mathx find2 search nothing --registry "$U"; at . find3 search mathx
	want "search prints the newest version and the description" "$WORK/find1.out" test "$(rc find1) $(text find1)" = '0 mathx@2.0.0  Tests "mathx"'
	want "nothing found, and no registry, are errors" "$WORK/find3.err" eval 'fails find2 "nothing in" && fails find3 "no registry is known"'
	app app; at app add1 add mathx@1 --registry "$U"; at app run1 run ${BACKEND:+--backend=$BACKEND}
	want "add takes the newest version that will do, and it runs" "$WORK/add1.err" test "$(rc add1) $(text run1)" = "0 110"
	want "odin.lock records version, checksum of the archive and of the files" "$T/app/odin.lock" test "$(grep -Ec '^version = "1.1.0"$|^checksum = "'"$(cut -c1-64 "$T/mathx/build/package/mathx-1.1.0.tar.sha256" | head -1)"'"$|^sha256 = "[0-9a-f]{64}"$|^req = "1"$' "$T/app/odin.lock")" = 4
	app newest; at newest add2 add mathx --registry "$U"
	want "add without a version takes the newest" "$T/newest/odin.toml" test "$(rc add2) $(grep -c '^mathx = { version = "2.0.0", registry = "'"$U"'" }$' "$T/newest/odin.toml")" = "0 1"
	app exact "[registry]\nurl = \"$U\"\n"; at exact add3 add mathx@=1.0.0; at exact add4 add mathx@=1.0.0 --name old
	want "a registry in odin.toml, an exact version, and another name for the package" "$T/exact/odin.toml" test "$(rc add3)$(rc add4) $(grep -c -e '^mathx = "=1.0.0"$' -e '^old = { version = "=1.0.0", package = "mathx" }$' "$T/exact/odin.toml") $(grep -c '^version = "1.0.0"$' "$T/exact/odin.lock")" = "00 2 2"
	app env; ( export ODIN_REGISTRY="$U"; at env add5 add mathx@~1.0 )
	want "\$ODIN_REGISTRY, which the manifest then names" "$T/env/odin.toml" test "$(rc add5) $(grep -c "registry = \"$U\"" "$T/env/odin.toml")" = "0 1"
	cp "$T/env/odin.toml" "$T/x"; at env add6 add nowhere --registry "$U"; at env add7 add mathx@9 --registry "$U"
	want "an unknown package or version changes nothing" "$WORK/add6.err" eval 'fails add6 "no package .nowhere." && fails add7 "meets .9." && cmp "$T/x" "$T/env/odin.toml"'

	# Two versions side by side, each private to the package that declares it.
	mkdir -p "$T/both/left" "$T/both/right"; printf '[package]\nname = "both"\n' >"$T/both/odin.toml"
	for n in left right; do
		v=1; [ $n = left ] || v=2
		printf '[package]\nname = "%s"\n[registry]\nurl = "%s"\n[dependencies]\nmathx = "%s"\n' $n "$U" $v >"$T/both/$n/odin.toml"; printf 'package %s\nimport "mathx"\nget :: proc() -> int { return mathx.value() }\n' $n >"$T/both/$n/a.odin"
	done
	printf 'package main\nimport "std:fmt"\nimport "left"\nimport "right"\nmain :: proc() { fmt.println(left.get(), right.get()) }\n' >"$T/both/main.odin"
	at both both run ${BACKEND:+--backend=$BACKEND}
	want "siblings have a version of their own, without a clash of symbols" "$WORK/both.err" test "$(text both) $(grep -Ec '^mount = "(left|right).mathx"' "$T/both/odin.lock")" = "110 200 2"
	printf 'package main\nimport "left"\nimport "mathx"\nmain :: proc() { left.get(); mathx.value() }\n' >"$T/both/main.odin"; at both both2 check
	want "and nobody else sees it" "$WORK/both2.err" fails both2 'E0432'
	# A package's own dependencies come from the registry that it came from.
	package user user 1.0.0 '[dependencies]\nmathx = "1"\n'; printf 'package user\nimport "mathx"\nvalue :: proc() -> int { return mathx.value() * 2 }\n' >"$T/user/a.odin"; at user pub_user publish --registry "$U"
	app deep '' user; at deep deep1 add user --registry "$U"; at deep deep2 run ${BACKEND:+--backend=$BACKEND}
	want "dependencies of dependencies are found in the same registry" "$WORK/deep1.err" test "$(rc pub_user)$(rc deep1) $(text deep2) $(grep -c 'mount = "user.mathx"' "$T/deep/odin.lock")" = "00 220 1"

	# So do those of the packages inside of it, unless its own manifest names a registry, as it did where it was made and checked.
	mkdir "$T/srv2"; "$python" tools/registry.py "$T/srv2" >"$T/url2" 2>>"$T/server.err" & other=$!
	for n in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ -s "$T/url2" ] && break; sleep 0.5; done; U2=$(tr -d '\r\n' <"$T/url2")
	for n in 1 2; do package util$n util 1.0.0; printf 'package util\nvalue :: proc() -> int { return %s0 }\n' $n >"$T/util$n/a.odin"; done
	at util1 pub_util1 publish --registry "$U"; at util2 pub_util2 publish --registry "$U2"
	package outer outer 1.0.0 "[registry]\nurl = \"$U2\"\n[dependencies]\ninner = { path = \"inner\" }\n"; mkdir "$T/outer/inner"; printf 'package outer\nimport "inner"\nvalue :: proc() -> int { return inner.value() }\n' >"$T/outer/a.odin"
	printf '[package]\nname = "inner"\n[dependencies]\nutil = "1"\n' >"$T/outer/inner/odin.toml"; printf 'package inner\nimport "util"\nvalue :: proc() -> int { return util.value() }\n' >"$T/outer/inner/a.odin"
	at outer pub_outer publish --registry "$U"; app uses_outer '' outer; at uses_outer outer1 add outer --registry "$U"; at uses_outer outer2 run ${BACKEND:+--backend=$BACKEND}
	want "the registry in a package's own manifest also counts for the packages inside of it" "$WORK/outer1.err" test "$(rc pub_outer)$(rc outer1) $(text outer2) $(grep -c '"name": "util", "req": "1", "registry": "'"$U2"'"' "$T/srv/index/ou/te/outer")" = "00 20 1"
	kill $other; wait $other 2>/dev/null

	# What is there twice could be read either way.
	app twice1 '[dependencies]\nmathx = { version = "1", version = "2" }\n'; app twice2 '[registry]\nurl = "https://a.example/"\nurl = "https://b.example/"\n'
	at twice1 twice1 check --registry "$U"; at twice2 twice2 check; { cat "$T/exact/odin.lock"; tail -1 "$T/exact/odin.lock"; } >"$T/x"; cp "$T/x" "$T/exact/odin.lock"; at exact twice3 check
	want "a key that is there twice is an error, in odin.toml and in odin.lock" "$WORK/twice3.err" eval 'fails twice1 ".version. is there twice" && fails twice2 ".url. is there twice" && fails twice3 "is there twice"'

	# yanked versions
	forge yank mathx 1.1.0
	app late; at late late1 add mathx@1 --registry "$U"
	want "yanked versions are skipped" "$T/late/odin.lock" test "$(rc late1) $(grep -c '^version = "1.0.0"$' "$T/late/odin.lock")" = "0 1"
	( export ODIN_CACHE_DIR="$T/fresh"; at app late2 run ${BACKEND:+--backend=$BACKEND} )
	want "but one that odin.lock names is still fetched" "$WORK/late2.err" test "$(text late2)" = 110
	at app late3 update; want "until it is updated" "$T/app/odin.lock" test "$(rc late3) $(grep -c '^version = "1.0.0"$' "$T/app/odin.lock")" = "0 1"
	at late late4 add mathx@=1.1.0 --registry "$U"; want "and it cannot be asked for" "$WORK/late4.err" fails late4 'was yanked'

	# Archives and index files that somebody has tampered with. The cache is new, so nothing was seen before.
	export ODIN_CACHE_DIR="$T/evil"
	app victim; cp "$T/victim/odin.toml" "$T/x"
	forge tamper mathx 2.0.0; at victim evil1 add mathx@2 --registry "$U"
	want "a wrong checksum stops everything before the archive is opened" "$WORK/evil1.err" eval 'fails evil1 "checksum mismatch" && [ ! -e "$T/evil/pkg" ] && [ -z "$(ls "$T/evil/registry/archives")" ] && cmp "$T/x" "$T/victim/odin.toml" && [ ! -e "$T/victim/odin.lock" ]'
	at newest evil2 check; want "also for a version that odin.lock names" "$WORK/evil2.err" fails evil2 "checksum mismatch"
	forged="dotdot dotdot_end absolute backslash drive stream outside sibling hidden non_ascii case_directory device empty_part dot control trailing again case file_below_file symlink through_symlink hardlink fifo device_node pax gnu truncated trailing_data huge_size gzip no_manifest other_name other_version"
	forged="$forged index_name index_cksum index_version index_no_yanked index_twice index_same_version"
	n=0; for k in $forged; do
		n=$((n+1)); forge "f_$k" 1.0.0 "$k"; at victim "forged_$k" add "f_$k" --registry "$U"
		fails "forged_$k" 'is refused|contains `|no valid odin.toml|in the index of' || { echo "$k:"; cat "$WORK/forged_$k.err"; }
	done >"$WORK/log" 2>&1
	want "$n kinds of archives and index files that lie, climb out, or link are refused" "$WORK/log" test ! -s "$WORK/log"
	want "and not one byte of them was written" "$WORK/log" test -z "$(ls "$T/evil/pkg")" -a -z "$(find "$T" -name '*escaped*'; ls /tmp/safe_odin_escaped.odin 2>/dev/null)" -a -z "$(cmp "$T/x" "$T/victim/odin.toml" 2>&1)"
	forge f_upward 1.0.0 upward; forge f_manifest 1.0.0 manifest_path
	for n in f_upward f_manifest; do
		app $n '' $n; at $n $n.add add $n --registry "$U"
		printf '[dependencies]\n%s = { version = "1", registry = "%s" }\n' $n "$U" >>"$T/$n/odin.toml"; at $n $n check
	done
	want "a package from a registry cannot import what is around it: neither add nor check accept it" "$WORK/f_upward.err" eval 'fails f_upward.add E0101 && fails f_upward E0101'
	want "nor can it mount that" "$WORK/f_manifest.err" eval 'fails f_manifest.add E0101 && fails f_manifest E0101'

	forge f_git 1.0.0 git; forge f_escapes 1.0.0 escapes
	for n in f_git f_escapes; do app $n '' $n; at $n $n add $n --registry "$U"; done
	want "nor make git fetch something" "$WORK/f_git.err" fails f_git 'cannot depend on git'
	want "nor send anything to the terminal but text" "$WORK/f_escapes.err" eval 'fails f_escapes "PWNED" && [ -z "$(tr -d "\n\t -~" <"$WORK/f_escapes.err")" ]'

	# Packages of a few lines that mount each other twice: each doubles the size of the tree.
	k=0; for n in 1 2 3 4 5 6 7 8 9 10 11; do
		if [ $n = 1 ]; then package fan1 fan1 1.0.0; printf 'package fan1\nx :: 1\n' >"$T/fan1/a.odin"
		else package fan$n fan$n 1.0.0 "[dependencies]\nx = { version = \"1\", package = \"fan$k\" }\ny = { version = \"1\", package = \"fan$k\" }\n"; printf 'package fan%s\nimport "x"\nimport "y"\n' $n >"$T/fan$n/a.odin"; fi
		k=$n; at fan$n fan$n publish --registry "$U"
	done
	want "a tree that grows without end is refused before it is large" "$WORK/fan11.err" eval '[ "$(rc fan10)" = 0 ] && fails fan11 "more than 2000 packages"'

	# A package that is about to be published can have a pin that is not what others will get.
	package pinned pinned 1.0.0 "[registry]\nurl = \"$U\"\n[dependencies]\nmathx = \"=1.0.0\"\n"; printf 'package pinned\nimport "mathx"\nx :: proc() -> int { return mathx.value() }\n' >"$T/pinned/a.odin"
	at pinned pinned1 check; sed 's/"=1.0.0"/"1"/' "$T/pinned/odin.toml" >"$T/x"; cp "$T/x" "$T/pinned/odin.toml"; sed 's/^req = .*/req = "1"/' "$T/pinned/odin.lock" >"$T/x"; cp "$T/x" "$T/pinned/odin.lock"; at pinned pinned2 publish --dry-run
	want "an older version in odin.lock is no reason to refuse a package" "$WORK/pinned2.err" test "$(rc pinned1)$(rc pinned2) $(grep -c '^version = "1.0.0"' "$T/pinned/odin.lock")" = "00 1"

	# Hands on the lockfile and on the cache
	export ODIN_CACHE_DIR="$T/clean"
	at late lock1 check; cp "$T/late/odin.lock" "$T/good.lock"
	k=0; for n in 's/^version = "1.*/version = "..\/..\/x"/' 's/^name = .*/name = "..\/x"/' 's/^checksum = .*/checksum = "..\/x"/' 's/^registry = .*/registry = "http:\/\/example.com"/' '/^checksum/d' 's/^sha256 = .*/sha256 = "'"$(printf '%064d' 0)"'"/'; do
		k=$((k+1)); sed "$n" "$T/good.lock" >"$T/late/odin.lock"; at late lock_$k check; fails lock_$k 'E0002|checksum mismatch' || { echo "$n"; cat "$WORK/lock_$k.err"; }
	done >"$WORK/log" 2>&1
	# The archive is a real one that the cache knows, but not this package's; or it is not what the manifest wants; or there are two.
	at uses_outer lock_outer check; { grep -v -e '^checksum' -e '^sha256' "$T/good.lock"; sed -n '/^mount = "outer"/,/^sha256/p' "$T/uses_outer/odin.lock" | grep -e '^checksum' -e '^sha256'; } >"$T/late/odin.lock"
	at late lock_other check; fails lock_other 'archive of .mathx. 1.0.0 is refused' || { echo other; cat "$WORK/lock_other.err"; } >>"$WORK/log"
	sed 's/^req = .*/req = "=1.1.0"/' "$T/good.lock" >"$T/late/odin.lock"; at late lock_req check; fails lock_req 'does not meet .=1.1.0.' || { echo req; cat "$WORK/lock_req.err"; } >>"$WORK/log"
	{ cat "$T/good.lock"; sed -n '/^\[\[/,$p' "$T/good.lock"; } >"$T/late/odin.lock"; at late lock_two check; fails lock_two 'two entries for .mathx.' || { echo two; cat "$WORK/lock_two.err"; } >>"$WORK/log"
	want "a lockfile that was tampered with is refused" "$WORK/log" test "$(rc lock1)" = 0 -a ! -s "$WORK/log"
	cp "$T/good.lock" "$T/late/odin.lock"
	n=$(sed -n 's/^checksum = "\(.*\)"/\1/p' "$T/good.lock"); echo x >>"$T/clean/registry/archives/$n.tar"; mv "$T/clean/pkg" "$T/clean/gone"
	at late cache1 check; want "a damaged archive in the cache is fetched again" "$WORK/cache1.err" eval '[ "$(rc cache1)" = 0 ] && cmp "$T/clean/registry/archives/$n.tar" "$T/srv/archives/mathx-1.0.0.tar"'
	n=$(sed -n 's/^sha256 = "\(.*\)"/\1/p' "$T/good.lock"); echo '// x' >>"$T/clean/pkg/$n/mathx.odin"
	at late cache2 check; want "changed sources in the store are noticed" "$WORK/cache2.err" fails cache2 'were modified'
	rm -r "$T/clean/pkg"

	# Where requests go
	at victim url1 add mathx --registry http://example.com; at victim url2 add mathx --registry http://127.0.0.1@example.com; at victim url3 add mathx --registry http://127.0.0.1.example.com/; at victim url4 add mathx --registry file:///etc
	want "plain http is for this machine only, and there are no other schemes" "$WORK/url1.err" test "$(cat "$WORK"/url[1-4].err | grep -c 'cannot be a registry')" = 4
	package token token 1.0.0 "[registry]\nurl = \"$U\"\n"; printf 'package token\nx :: 1\n' >"$T/token/a.odin"
	( export ODIN_REGISTRY_TOKEN=secret123; at token token1 publish; at token token2 publish --registry "$U" )
	want "a token is not sent to a registry that only the manifest names" "$WORK/token1.err" fails token1 'only sent to a registry that you name yourself'
	want "but to one that is named" "$WORK/token2.err" test "$(rc token2) $(cat "$WORK"/token[12].*  | grep -c secret123)" = "0 0" -a -z "$(ls "$T/clean/registry" | grep tmp)"
	want "what has not changed is not sent again" "$T/srv/log" grep -q 'GET /index/ma/th/mathx.* 304' "$T/srv/log"

	( export http_proxy=http://127.0.0.1:9 all_proxy=http://127.0.0.1:9 NO_PROXY= no_proxy=; at env proxy1 add mathx@=1.0.0 --registry "$U" )
	want "nor anything to a proxy, if the registry is on this machine" "$WORK/proxy1.err" test "$(rc proxy1)" = 0

	kill $server; wait $server 2>/dev/null
	at late off1 check; at victim off2 add mathx --registry "$U"
	want "with a lockfile and a cache no registry is needed" "$WORK/off1.err" test "$(rc off1)" = 0
	want "without one, the error says so" "$WORK/off2.err" fails off2 'cannot reach'
}

# Upstream's own packages as Safe Odin, against the originals built with stock Odin; see tests/upstream_compat/README.md.
phase11() {
	local T="$WORK/phase11"
	mkdir "$T"; tier2; tier3
}

# compare <package>...: one harness, built by stock Odin from upstream's packages, and by Safe Odin from the
# ports with every C compiler there is. It has to print the same, to the byte.
compare() {
	local p n b m jobs=0
	for p in "$@"; do
		n=$(basename "$p"); mkdir "$T/$n"
		reference "$p" "$T/$n" & jobs=$((jobs+1))
		for b in $COMPARED; do for m in debug release; do
			[ $((jobs%4)) != 0 ] || wait
			ported "$p" "$T/$n/$b.$m" $b $m & jobs=$((jobs+1))
		done; done
	done; wait
	for p in "$@"; do
		n=$(basename "$p")
		want "$n: stock Odin and upstream's packages give $(wc -l <"$T/$n/want" | tr -d ' ') lines to compare with" "$T/$n/want.log" test "$(cat "$T/$n/want.rc")" = 0 -a -s "$T/$n/want"
		grep -o 'vectors that failed: .*' "$T/$n/want" >"$WORK/log"
		want "$n: and no vector of upstream's tests fails" "$WORK/log" test "$(sort -u "$WORK/log")" = "vectors that failed: 0"
		for b in $COMPARED; do for m in debug release; do
			{ echo "exit code $(cat "$T/$n/$b.$m.rc")"; cat "$T/$n/$b.$m.err"; cmp "$T/$n/want" "$T/$n/$b.$m.out"; diff "$T/$n/want" "$T/$n/$b.$m.out" | head -10; } >"$WORK/log" 2>&1
			want "$n: $b $m prints the same, without a finding of the sanitizers and without a leak" "$WORK/log" same_output "$T/$n/$b.$m" "$T/$n/want"
		done; done
	done
}
reference() { # reference <package> <directory>: leaves want{,.rc,.log} there
	{ "$ROOT/tests/upstream_compat/stock.sh" "$HOST_ODIN" "$1" "$2/stock" && "$2/stock/stock" >"$2/want"; } >"$2/want.log" 2>&1 </dev/null
	echo $? >"$2/want.rc"
}
ported() { # ported <package> <directory> <backend> <mode>: leaves <directory>.{out,rc,err}. Each has its own, for the results go to `build/`
	cp -R "$1" "$2"
	{ "$ODIN" build --no-cache --backend="$3" $([ "$4" = debug ] || echo --release) -o "$2/program$EXE" "$2" && "$2/program$EXE" >"$2.out"; } >"$2.err" 2>&1 </dev/null
	echo $? >"$2.rc"
}
# Debug builds end with exit code 101 if an allocation is still live, and with that of the sanitizer if it found something; FTLC only says so.
same_output() { [ "$(cat "$1.rc")" = 0 ] && cmp -s "$2" "$1.out" && ! grep -qE 'runtime error|Sanitizer|^panic' "$1.err"; }

tier_setup() {
	EXE=${EXE:-}
	COMPARED=${BACKEND:-ftlc clang gcc}
	"$ODIN" fmt --check tests/upstream_compat/tier"$1" >"$WORK/log" 2>&1
	want "tier $1 is formatted" "$WORK/log" test $? = 0
	grep -rnwE '^[^/]*unsafe' tests/upstream_compat/tier"$1" --include='*.odin' >"$WORK/log"
	want "tier $1 has no unsafe block" "$WORK/log" test ! -s "$WORK/log"
}

tier2() {
	tier_setup 2
	compare $(ls -d tests/upstream_compat/tier2/*)
}

tier3() {
	tier_setup 3
	compare tests/upstream_compat/tier3
	cp -R tests/upstream_compat/tier3/json "$T/package"
	run json_test test --no-cache ${BACKEND:+--backend=$BACKEND} "$T/package"
	want "json: its own tests pass: $(tail -n 1 "$WORK/json_test.out")" "$WORK/json_test.err" passes_all json_test
	( cd "$T/package" && "$ODIN" publish --dry-run >"$WORK/publish.out" 2>"$WORK/publish.err"; echo $? >"$WORK/publish.rc" )
	want "json: is a package that can be published" "$WORK/publish.err" test "$(rc publish)" = 0
}
passes_all() { [ "$(rc "$1")" = 0 ] && ! grep -qE 'runtime error|Sanitizer' "$WORK/$1.err"; }

# How deep and how long a program may be, and what that costs the compiler. The programs are made by tests/phase12_limits.
phase12() {
	local T="$WORK/phase12" python k n b m RUNS jobs=0 kinds="calls named_calls generic_calls owned_calls or_else or_return conversions sums blocks ifs loops defers aliases"
	mkdir "$T"
	for python in python3 python; do "$python" -c 'import sys; sys.exit(sys.version_info < (3, 7))' 2>/dev/null && break; done
	make() { mkdir -p "$T/$1"; "$python" tests/phase12_limits/programs.py "$2" "$3" >"$T/$1/main.odin"; }

	# The stack that a system gives to a program must not matter, so here it is the smallest one around: 1 MB.
	small() { ( ulimit -s 1024 2>/dev/null; run "$@" ); }
	for k in $kinds; do for n in 130 400 1000; do
		make "$k$n" deep:$k $n
		[ $((jobs%4)) != 0 ] || wait
		small "$k$n" check --no-cache "$T/$k$n" & jobs=$((jobs+1))
	done; done; wait; jobs=0
	for k in $kinds; do
		want "130 nested $k are accepted" "$WORK/${k}130.err" test "$(rc "${k}130")" = 0
		for n in 400 1000; do want "$n nested $k are too deep, and nothing worse" "$WORK/$k$n.err" too_deep "$k$n"; done
	done
	make deep_run deep:calls 190; small deep_run build --no-cache ${BACKEND:+--backend=$BACKEND} "$T/deep_run"
	want "190 nested calls can be built, too" "$WORK/deep_run.err" test "$(rc deep_run)" = 0

	# 1000 statements that own memory, and leave in between. The compiler is measured alone, without the C compiler.
	printf '#!/bin/sh\nfor f; do :; done\n: >"$f"\n' >"$T/no_cc"; chmod +x "$T/no_cc"
	"$python" tests/phase12_limits/programs.py expected 1000 >"$T/expected.txt"
	for k in or_return return or_return_pairs return_pairs or_return_kept return_kept or_return_moved defer defer_or_return defer_moved defer_lent defer_taken; do
		make "long_$k" $k 1000
		"$python" tests/phase12_limits/peak.py "$T/$k.peak" "$ODIN" check --no-cache "$T/long_$k" >/dev/null 2>"$WORK/log"
		[ -n "${EXE:-}" ] || FTLC="$T/no_cc" "$python" tests/phase12_limits/peak.py "$T/$k.peak" "$ODIN" build --no-cache --backend=ftlc "$T/long_$k" >/dev/null 2>>"$WORK/log"
		cat "$T/$k.peak" >>"$WORK/log"
		want "1000 statements that own memory, $k: $(awk '{ printf "%s%d MB in %.1f s", (NR > 1 ? ", and to C23 " : "checked with "), $2, $3 }' "$T/$k.peak")" "$WORK/log" frugal "$T/$k.peak" 192
	done
	make wrong_way wrong_way 1100; run wrong_way check --no-cache "$T/wrong_way"
	want "of 1101 ways out, the error is reported at the one that is wrong" "$WORK/wrong_way.err" test "$(rc wrong_way)" = 1 -a "$(grep -c '^error\[' "$WORK/wrong_way.err")" = 1 -a "$(grep -A1 '^error\[E0382\]' "$WORK/wrong_way.err" | grep -c 'main.odin:1106:')" = 1
	# 300 types, each made of two of the one before: 2^300 parts, if their names or their types in C were written out.
	for k in structs maps unions procs instances; do
		make "doubled_$k" "doubled:$k" 300
		"$python" tests/phase12_limits/peak.py "$T/doubled_$k.peak" "$ODIN" check --no-cache "$T/doubled_$k" >/dev/null 2>"$WORK/log"
		want "300 $k of two of the one before: checked with $(awk '{ printf "%d MB in %.1f s", $2, $3 }' "$T/doubled_$k.peak")" "$WORK/log" frugal "$T/doubled_$k.peak" 64
		run "doubled_$k" run --no-cache ${BACKEND:+--backend=$BACKEND} "$T/doubled_$k"
		want "and built and run" "$WORK/doubled_$k.err" test "$(rc "doubled_$k") $(cat "$WORK/doubled_$k.out")" = "0 0"
	done
	# Generics that lead to two others each: 2^40 of them, or no end.
	for k in types "chosen types" procedures "long procedures" "wide procedures" "nested procedures" "wide types" aliases blocks chains; do
		m="endless_${k// /_}"; make "$m" "endless:$k" 0
		"$python" tests/phase12_limits/peak.py "$T/$m.peak" "$ODIN" check --no-cache "$T/$m" >/dev/null 2>"$WORK/$m.err"
		want "endless $k are reported once: $(awk '{ printf "%d MB in %.1f s", $2, $3 }' "$T/$m.peak")" "$WORK/$m.err" \
			test "$(awk '{ print ($1 == 1 && $2 < 2048) }' "$T/$m.peak") $(grep -c '^error\[' "$WORK/$m.err") $(grep -c '^error\[E0275\]' "$WORK/$m.err")" = "1 1 1"
	done
	mkdir -p "$T/endless_used/lib"; sed 's/^package main/package lib/; s/^main ::.*/go :: proc() -> int { return f(1) }/' "$T/endless_procedures/main.odin" >"$T/endless_used/lib/lib.odin"
	printf 'package main\n\nimport "lib"\n\ntwo :: proc() -> (Nope, int) { if true { return .A, 1 }; return {}, 1 }\n\nmain :: proc() { _ = lib.f(1) + lib.go() }\n' >"$T/endless_used/main.odin"
	"$ODIN" check --no-cache "$T/endless_used" >/dev/null 2>"$WORK/used.err"
	want "nor are they by a package that uses them" "$WORK/used.err" test "$(grep -c '^error\[' "$WORK/used.err") $(grep -c '^error\[E0275\]' "$WORK/used.err") $(grep -c '^error\[E0425\]' "$WORK/used.err")" = "2 1 1"
	# What one package leaves out for that, another one that has nothing to do with it may need.
	mkdir -p "$T/endless_beside/b" "$T/endless_beside/c"
	printf 'package c\n\nimport "std:mem"\n\ngo :: proc() -> int {\n\txs, ys := [dynamic]int{1, 2}, [dynamic]int{0, 0}\n\treturn mem.copy_items(inout ys[:], xs[:])\n}\n' >"$T/endless_beside/c/c.odin"
	{ sed 's/^package c/package b/; s/return \(.*\)/n := \1; x: S0(int); _ = x; return n/' "$T/endless_beside/c/c.odin"; grep '^S[0-9]* ::' "$T/endless_chosen_types/main.odin"; } >"$T/endless_beside/b/b.odin"
	printf 'package main\n\nimport "b"\nimport "c"\n\nmain :: proc() { _ = b.go() + c.go() }\n' >"$T/endless_beside/main.odin"
	"$ODIN" check --no-cache "$T/endless_beside" >/dev/null 2>"$WORK/beside.err"
	want "and a package beside it is checked as ever" "$WORK/beside.err" test "$(grep -c '^error\[' "$WORK/beside.err") $(grep -c '^error\[E0275\]' "$WORK/beside.err")" = "1 1"
	# 30,000 in each of two packages, and one of them is from the cache the second time.
	mkdir -p "$T/many_cached/lib"
	awk 'BEGIN { print "package lib\n\nS :: struct($A: typeid) { a: A }\nMany :: struct {"; for (i = 1; i <= 30000; i++) print "\tx" i ": [dynamic]S([" i "]u8),"; print "}\n\nmake_many :: proc() -> Many { return {} }" }' >"$T/many_cached/lib/lib.odin"
	{ printf 'package main\n\nimport "lib"\n'; sed '1d; s/u8/u16/; s/^make_many.*/main :: proc() { a, b := lib.make_many(), Many{}; _ = a; _ = b }/' "$T/many_cached/lib/lib.odin"; } >"$T/many_cached/main.odin"
	ODIN_CACHE_DIR="$T/many_cache" "$ODIN" check "$T/many_cached" >/dev/null 2>"$WORK/many1"; echo "$?" >"$WORK/many"
	echo "// changed" >>"$T/many_cached/main.odin"
	ODIN_CACHE_DIR="$T/many_cache" "$ODIN" check "$T/many_cached" >/dev/null 2>"$WORK/many2"; echo "$?" >>"$WORK/many"
	want "the limit of a package does not depend on what is cached" "$WORK/many2" test "$(tr '\n' ' ' <"$WORK/many")$(grep -c 'Fresh.*lib' "$WORK/many2")" = "0 0 1"
	make doubled_1000 doubled:structs 1000
	"$python" tests/phase12_limits/peak.py "$T/doubled_1000.peak" "$ODIN" check --no-cache "$T/doubled_1000" >/dev/null 2>"$WORK/log"
	want "1000 types, one made of the other: $(awk '{ printf "%d MB in %.1f s", $2, $3 }' "$T/doubled_1000.peak")" "$WORK/log" frugal "$T/doubled_1000.peak" 64
	# C compilers need half a minute for the pairs, and GCC 7 GB, so these are for FTLC.
	RUNS=; for k in or_return return or_return_kept defer; do for b in ${BACKEND:-ftlc clang gcc}; do RUNS="$RUNS $k.$b"; done; done
	[ -n "${BACKEND:-}" ] || RUNS="$RUNS or_return_pairs.ftlc return_pairs.ftlc return_kept.ftlc or_return_moved.ftlc defer_or_return.ftlc defer_moved.ftlc defer_lent.ftlc defer_taken.ftlc"
	for m in $RUNS; do k=${m%.*} b=${m#*.}
		[ $((jobs%3)) != 0 ] || wait # GCC takes 2 GB, so never two of these
		cp -R "$T/long_$k" "$T/$k.$b"
		run "$k.$b" run --no-cache --backend=$b "$T/$k.$b" & jobs=$((jobs+1))
	done; wait
	for m in $RUNS; do k=${m%.*} b=${m#*.}
		diff "$T/expected.txt" "$WORK/$k.$b.out" >>"$WORK/$k.$b.err"
		want "$k: every way out drops what there is, built by $b" "$WORK/$k.$b.err" test "$(rc "$k.$b")" = 0 -a "$(grep -cE 'runtime error|Sanitizer|^panic|^[<>]' "$WORK/$k.$b.err")" = 0
	done

	# What a fixture says is written by hand; that stock Odin does the same is for stock Odin to say.
	k=tests/phase5_codegen/runs/written_order
	tests/upstream_compat/stock.sh "$HOST_ODIN" $k "$T/stock" >"$WORK/log" 2>&1 && "$T/stock/stock" >"$T/stock.out" 2>>"$WORK/log"
	diff "$k/expected.txt" "$T/stock.out" >>"$WORK/log" 2>&1; want "stock Odin evaluates named arguments and fields in the same order" "$WORK/log" test $? = 0
}
too_deep() { [ "$(rc "$1")" = 1 ] && [ "$(grep '^error\[' "$WORK/$1.err" | sed -E 's/more than (400|1000) levels/more than N levels/; s/ yet$//' | sort -u)" = "error[E0658]: code nested more than N levels deep: not supported by Safe Odin" ]; }
# frugal <file of peak.py> <MB>: everything in it succeeded within that.
frugal() { awk -v most="$2" '$1 != 0 || $2 > most { bad = 1 } END { exit bad || NR == 0 }' "$1"; }
