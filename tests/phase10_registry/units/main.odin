// The compiler's own packages for JSON, versions and archives, which the gate copies next to this file.
package main

import "json"
import "semver"
import "std:fmt"
import "std:strings"
import "tar"

failed :: proc(what, about: string) { fmt.printfln("wrong: %s: %s", what, about) }

versions :: proc() {
	order := [?]string{"0.0.1", "0.1.0-alpha", "0.1.0-alpha.1", "0.1.0-alpha.beta", "0.1.0-beta", "0.1.0-beta.2", "0.1.0-beta.11", "0.1.0-rc.1", "0.1.0", "0.1.1", "0.9.0", "0.10.0", "1.0.0-1", "1.0.0-a", "1.0.0", "1.0.10", "2.0.0"}
	for a, i in order {
		x, ok := semver.parse(a)
		if !ok { failed("version", a) }
		for b, j in order {
			y, _ := semver.parse(b)
			c := semver.compare(x, y)
			if (c < 0) != (i < j) || (c > 0) != (i > j) { failed(a, b) }
		}
	}
	for s in ([]string{"", "1", "1.2", "1.2.3.4", "01.2.3", "1.02.3", "1.2.3-", "1.2.3-01", "1.2.3-a..b", "1.2.3+", "v1.2.3", "1.2.x", " 1.2.3", "1.2.3-a_b", "-1.2.3", "1.2.3/..", "99999999999999999999.0.0", "1.*", "*"}) {
		if _, ok := semver.parse(s); ok { failed("no version", s) }
	}
	Case :: struct { req, yes, no: string }
	cases := [?]Case{
		{"1.2.3", "1.2.3 1.2.4 1.9.0", "1.2.2 2.0.0 0.9.0 1.3.0-a 2.0.0-a"},
		{"0.2.3", "0.2.3 0.2.9", "0.3.0 0.2.2 1.0.0"},
		{"0.0.3", "0.0.3", "0.0.4 0.0.2"},
		{"1", "1.0.0 1.9.9", "2.0.0 0.9.9"},
		{"0", "0.0.0 0.9.9", "1.0.0"},
		{"0.0", "0.0.0 0.0.9", "0.1.0"},
		{"^1.2", "1.2.0 1.9.0", "1.1.9 2.0.0"},
		{"~1.2.3", "1.2.3 1.2.9", "1.3.0 1.2.2"},
		{"~1.2", "1.2.0 1.2.9", "1.3.0"},
		{"~1", "1.0.0 1.9.0", "2.0.0"},
		{"=1.2.3", "1.2.3 1.2.3+build", "1.2.4 1.2.3-a"},
		{"=1.2", "1.2.0 1.2.9", "1.3.0"},
		{"1.*", "1.0.0 1.9.0", "2.0.0 0.9.0"},
		{"1.2.*", "1.2.0 1.2.9", "1.3.0"},
		{"*", "0.0.1 9.9.9", "1.0.0-a"},
		{">=1.2, <2", "1.2.0 1.9.9", "2.0.0 1.1.9"},
		{">1.2", "1.3.0", "1.2.9"},
		{">1.2.3", "1.2.4 2.0.0", "1.2.3"},
		{"<=1.2", "1.2.9 0.1.0", "1.3.0"},
		{"<=1.2.3", "1.2.3", "1.2.4"},
		{"<1.2.3", "1.2.2", "1.2.3"},
		{"1.0.0-beta", "1.0.0-beta 1.0.0-rc 1.0.0 1.1.0", "1.0.0-alpha 1.1.0-a 2.0.0"},
		{">1.0.0-a", "1.0.0-a.1 1.0.0-b 1.0.0", "1.0.0-a"},
		{"^1, <2.0.0-beta", "1.9.0 1.0.0", "2.0.0-alpha 2.0.0"},
		{"~1.2, <1.3.0-beta", "1.2.9", "1.3.0-alpha 1.3.0"},
		{">1.2.3, <=1.2.4-rc", "1.2.4-rc 1.2.4-beta", "1.2.4 1.2.3"},
		{"=1.0.0-a", "1.0.0-a", "1.0.0 1.0.0-a.1"},
		{">=1", "1.0.0 7.0.0", "0.9.0 2.0.0-a"},
		{"<2", "1.9.9 0.0.0", "2.0.0 2.0.0-a"},
		{"~1.2.3-b", "1.2.3-b 1.2.3 1.2.9", "1.2.3-a 1.3.0 1.2.4-c"},
		{"<=1.0.0-b", "1.0.0-b 1.0.0-a 0.9.0", "1.0.0-b.1 1.0.0"},
	}
	for c in cases {
		if !semver.is_requirement(c.req) { failed("requirement", c.req) }
		for s in strings.split(c.yes, " ") {
			v, _ := semver.parse(s)
			if !semver.meets(v, c.req) { failed(c.req, s) }
		}
		for s in strings.split(c.no, " ") {
			v, _ := semver.parse(s)
			if semver.meets(v, c.req) { failed(c.req, s) }
		}
	}
	for s in ([]string{"", ",", "1,", "latest", "1.2.3 2", "==1", "1.*.2", "^", "1.2-a", "../x"}) {
		if semver.is_requirement(s) { failed("no requirement", s) }
	}
}

documents :: proc() {
	d, ok := json.parse(` { "a" : [ 1 , -2.5e+3, true, false, null, {} , [] ], "s": "x\"\\\/\n\u00e9\ud83d\ude00é", "o": {"s": "in"} } `)
	if !ok { failed("json", "all") }
	s, given := json.member_text(d, d.root, "s")
	if !given || s != "x\"\\/\né😀é" { failed("json", s) }
	count := 0
	for v := json.first(d, json.member(d, d.root, "a")); v != 0; v = json.next(d, v) { count += 1 }
	if count != 7 || json.text(d, json.next(d, json.first(d, json.member(d, d.root, "a")))) != "-2.5e+3" { failed("json", "list") }
	if json.kind(d, json.member(d, d.root, "none")) != .Missing || json.kind(d, json.member(d, json.member(d, d.root, "none"), "x")) != .Missing { failed("json", "missing") }
	again, read := json.parse(json.quote(s))
	if !read || json.text(again, again.root) != s { failed("json", "quote") }
	deep := strings.builder_make()
	for _ in 0..<100000 { strings.write_byte(inout deep, '[') }
	if _, fine := json.parse(strings.finish(sink deep)); fine { failed("json", "deep") }
	for text in ([]string{"", " ", "{", "[1,]", `{"a":1,}`, `{"a" 1}`, `{a:1}`, "01", "1.", "-", "+1", "tru", "nul", `"a`, `"\x"`, `"\ud800"`, `"\udc00"`, `"\u12"`, "\"a\nb\"",
		"\"\xff\"", "1 2", "{} x", `{"a":1,"a":2}`, `{"a":1,"\u0061":2}`, "'a'", "NaN", "[1 2]"}) {
		if _, fine := json.parse(text); fine { failed("json accepts", text) }
	}
}

file :: proc(path, text: string) -> tar.File {
	f := tar.File{path = String(path)}
	for i in 0..<len(text) { append(inout f.data, text[i]) }
	return f
}

archives :: proc() {
	long := strings.builder_make()
	for _ in 0..<12 { strings.write_string(inout long, "a_long_directory/") }
	strings.write_string(inout long, "name.odin")
	files: [dynamic]tar.File
	append(inout files, file("p-1.0.0/a.odin", "one"), file("p-1.0.0/empty", ""), file("p-1.0.0/x y/two.c", "two"), file(strings.finish(sink long), "three"))
	bytes, err := tar.write(files[:])
	if err != "" || len(bytes)%512 != 0 { failed("tar", err) }
	back, refused := tar.read(bytes[:])
	if refused != "" || len(back) != len(files) { failed("tar", refused) }
	for f, i in back { if f.path != files[i].path || strings.from_bytes(f.data[:]) != strings.from_bytes(files[i].data[:]) { failed("tar", f.path) } }
	// Every byte that is changed is noticed or harmless, and no prefix is taken for a whole.
	odd := 0
	for i in 0..<1536 {
		bytes[i] ~= 0x5a
		if changed, noticed := tar.read(bytes[:]); noticed == "" && (i < 512 || i >= 515) { if len(changed) != len(files) || i < 512 { odd += 1 } }
		bytes[i] ~= 0x5a
	}
	if odd != 0 { failed("tar", "a changed header is accepted") }
	for n := 0; n < len(bytes); n += 256 { if _, noticed := tar.read(bytes[:n]); noticed == "" { failed("tar", "a part is accepted") } }
	for path in ([]string{"", "/a", "../a", "a/../b", "a/..", "a//b", "a/", "./a", "a/.b", "a\\b", "c:a", "a\nb", "a\x00b", "con", "x/Aux.odin", "COM1", "a.", "a /b", " a", "a*", "\xff", "ü"}) {
		if tar.bad_path(path) == "" { failed("path", path) }
	}
	for path in ([]string{"a", "a/b.c", "console", "com", "a b", "a..b", "com10"}) { if why := tar.bad_path(path); why != "" { failed(path, why) } }
	twice: [dynamic]tar.File
	append(inout twice, file("a/B", ""), file("A/b", ""))
	cased: [dynamic]tar.File
	append(inout cased, file("sub/a", ""), file("Sub/b", ""))
	if _, refused_cased := tar.write(cased[:]); refused_cased == "" { failed("tar", "directories that differ in case") }
	if _, refused_twice := tar.write(twice[:]); refused_twice == "" { failed("tar", "collision") }
	if tar.printable("a\x1b[31m\u202eb\nc\u200b") != "a?[31m?b c?" { failed("printable", tar.printable("a\x1b[31m\u202eb\nc\u200b")) }
}

main :: proc() {
	versions()
	documents()
	archives()
	fmt.println("done")
}
