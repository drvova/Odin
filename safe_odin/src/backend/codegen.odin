// Code generation. `Codegen_Backend` is the only thing the driver knows about the target language;
// the C23 + FTLC pair below is one implementation of it.
package backend

import "core:fmt"
import "core:strconv"
import "core:strings"

// Where an item goes in the finished program.
Section :: enum { Fwd, Type, Proto, Global, Func, Init, Main, Test, Foreign }

// One definition. Items are deduplicated by section and name: equal names must mean equal text.
Item :: struct {
	section: Section,
	name:    string,
	note:    string, // Test: name shown to the user; Foreign: symbol to link against
	text:    string,
	origin:  int,    // Foreign: 0 for a library, 1+i for C source i of the package, -1 for one of them
}

// The generated code of one package. It refers to its own place in the tree only through two
// placeholder bytes, so it can be stored once and used wherever the same package is mounted.
Fragment :: struct {
	items: [dynamic]Item,
}

@(private) SELF :: "\x01" // the package's symbol prefix
@(private) DIR  :: "\x02" // the package's directory, in panic locations

Unit :: struct {
	pkg:      ^Package,
	fragment: Fragment,
}

Program :: struct {
	units:   []Unit, // bottom-up; the root package is last
	test:    bool,
	release: bool,
	dir:     string, // where intermediate files go
	output:  string,
	name:    string,
	verbose: bool,
	compiler: string, // of the backend
}

Codegen_Backend :: struct {
	name:     string,
	language: string, // what `lower` produces; backends that agree on it share cached fragments
	compiler: string, // the C compiler to run, if the backend leaves a choice
	// Translates verified MIR. Must not depend on where in the tree the package is mounted.
	lower: proc(sink: ^Sink, m: ^Module) -> Fragment,
	// Joins the fragments and produces the executable at `output`.
	build: proc(p: Program) -> (err: string),
}

BACKENDS :: "`ftlc`, `cc`, `clang` or `gcc`"

// The backend called `name`, or the default for this machine.
find_backend :: proc(name: string) -> (b: Codegen_Backend, ok: bool) {
	name := name
	if name == "" { name = "ftlc" if ODIN_OS == .Linux && ODIN_ARCH == .amd64 else "cc" }
	switch name {
	case "ftlc": return {name = name, language = "c23", lower = lower_to_c, build = build_with_ftlc}, true
	case "cc", "clang", "gcc": return {name = name, language = "c23", compiler = name, lower = lower_to_c, build = build_with_cc}, true
	}
	return {}, false
}

// The text form kept in the cache.
write_fragment :: proc(f: Fragment) -> string {
	b := strings.builder_make()
	for it in f.items {
		fmt.sbprintf(&b, "%d %d %d %d %d\n", int(it.section), it.origin, len(it.name), len(it.note), len(it.text))
		strings.write_string(&b, it.name)
		strings.write_string(&b, it.note)
		strings.write_string(&b, it.text)
	}
	return strings.to_string(b)
}

read_fragment :: proc(text: string) -> (f: Fragment, ok: bool) {
	rest := text
	for rest != "" {
		end := strings.index_byte(rest, '\n')
		if end < 0 { return }
		parts := strings.split(rest[:end], " ")
		rest = rest[end+1:]
		if len(parts) != 5 { return }
		n: [5]int
		for p, i in parts { n[i] = strconv.parse_int(p) or_return }
		if n[0] < 0 || n[0] > int(max(Section)) || n[2] < 0 || n[3] < 0 || n[4] < 0 || n[2]+n[3]+n[4] > len(rest) { return }
		it := Item{section = Section(n[0]), origin = n[1]}
		it.name = rest[:n[2]]
		it.note = rest[n[2]:][:n[3]]
		it.text = rest[n[2]+n[3]:][:n[4]]
		rest = rest[n[2]+n[3]+n[4]:]
		append(&f.items, it)
	}
	return f, true
}

// The package's home directory as it appears in panic locations: relative to the root, "" or "a/b/".
@(private)
home_prefix :: proc(p: ^Package) -> string {
	rel := p.rel
	if p.dir != p.home { rel = strings.trim_suffix(strings.trim_suffix(rel, "src"), "/") }
	return "" if rel == "" else strings.concatenate({rel, "/"})
}

// Replaces every mention of the package's own place in the tree by placeholders. Child packages live
// below it, so their symbols move along; it cannot mention anything else.
unplace_text :: proc(p: ^Package, text: string) -> string {
	self := strings.concatenate({path_cname(p), "__"})
	b := strings.builder_make()
	at := 0
	for i := 0; i < len(text); {
		switch {
		case strings.has_prefix(text[i:], "'\"'"): i += 3
		case text[i] == '"':
			// What a string literal says is not a mention.
			for i += 1; i < len(text) && text[i] != '"'; i += 1 { if text[i] == '\\' { i += 1 } }
			i += 1
		case strings.has_prefix(text[i:], self):
			strings.write_string(&b, text[at:i])
			strings.write_string(&b, SELF + "__")
			i += len(self)
			at = i
		case: i += 1
		}
	}
	strings.write_string(&b, text[min(at, len(text)):])
	return strings.to_string(b)
}

// The inverse, for wherever the package is mounted now.
place_text :: proc(p: ^Package, text: string) -> string {
	s, _ := strings.replace_all(text, SELF, path_cname(p))
	s, _ = strings.replace_all(s, DIR, home_prefix(p))
	return s
}
