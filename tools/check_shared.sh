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

# Packages from a registry: `odin search`, `add`, `publish`, and what a registry must not be able to do.
phase10() {
	local T="$WORK/phase10" U n k v server python forged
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
	forged="dotdot dotdot_end absolute backslash drive stream outside sibling hidden device empty_part dot control trailing again case file_below_file symlink through_symlink hardlink fifo device_node pax gnu truncated trailing_data huge_size gzip no_manifest other_name other_version"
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

	# Hands on the lockfile and on the cache
	export ODIN_CACHE_DIR="$T/clean"
	at late lock1 check; cp "$T/late/odin.lock" "$T/good.lock"
	k=0; for n in 's/^version = "1.*/version = "..\/..\/x"/' 's/^name = .*/name = "..\/x"/' 's/^checksum = .*/checksum = "..\/x"/' 's/^registry = .*/registry = "http:\/\/example.com"/' '/^checksum/d' 's/^sha256 = .*/sha256 = "'"$(printf '%064d' 0)"'"/'; do
		k=$((k+1)); sed "$n" "$T/good.lock" >"$T/late/odin.lock"; at late lock_$k check; fails lock_$k 'E0002|checksum mismatch' || { echo "$n"; cat "$WORK/lock_$k.err"; }
	done >"$WORK/log" 2>&1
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

	kill $server; wait $server 2>/dev/null
	at late off1 check; at victim off2 add mathx --registry "$U"
	want "with a lockfile and a cache no registry is needed" "$WORK/off1.err" test "$(rc off1)" = 0
	want "without one, the error says so" "$WORK/off2.err" fails off2 'cannot reach'
}
