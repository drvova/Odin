// Code generation. `Codegen_Backend` is the only thing the driver knows about the target language;
// the C23 + FTLC pair below is one implementation of it.
package backend

import "std:fmt"
import "std:strings"

// Where an item goes in the finished program.
Section :: enum { Fwd, Type, Proto, Global, Func, Init, Main, Test, Foreign }

// One definition. Items are deduplicated by section and name: equal names must mean equal text.
Item :: struct {
	section: Section,
	name:    String,
	note:    String, // Test: name shown to the user; Foreign: symbol to link against
	text:    String,
	origin:  int, // Foreign: 0 for a library, 1+i for C source i of the package, -1 for one of them
}

// The generated code of one package. It refers to its own place in the tree only through two
// placeholder bytes, so it can be stored once and used wherever the same package is mounted.
Fragment :: struct {
	items: [dynamic]Item,
}

@(private) SELF :: "\x01" // the package's symbol prefix
@(private) DIR  :: "\x02" // the package's directory, in panic locations

Unit :: struct {
	pkg:      Package_Id,
	fragment: Fragment,
}

Program :: struct {
	units:    [dynamic]Unit, // bottom-up; the root package is last
	test:     bool,
	release:  bool,
	dir:      string, // where intermediate files go
	output:   string,
	name:     string,
	verbose:  bool,
	compiler: string, // of the backend
}

Codegen_Backend :: struct {
	name:     string,
	language: string, // what `lower` produces; backends that agree on it share cached fragments
	compiler: string, // the C compiler to run, if the backend leaves a choice
	// Translates verified MIR. Must not depend on where in the tree the package is mounted.
	lower: proc(c: Checker, m: Module) -> Fragment,
	// Joins the fragments and produces the executable at `output`, or says what went wrong.
	build: proc(c: Checker, p: Program) -> String,
}

BACKENDS :: "`ftlc`, `cc`, `clang` or `gcc`"

// The backend called `name`, or the default for this machine.
find_backend :: proc(name: string) -> (b: Codegen_Backend, ok: bool) {
	wanted := name
	if wanted == "" { wanted = "ftlc" if ODIN_OS == .Linux && ODIN_ARCH == .amd64 else "cc" }
	switch wanted {
	case "ftlc":  return Codegen_Backend{name = "ftlc", language = "c23", lower = lower_to_c, build = build_with_ftlc}, true
	case "cc":    return with_cc("cc"), true
	case "clang": return with_cc("clang"), true
	case "gcc":   return with_cc("gcc"), true
	}
	return Codegen_Backend{}, false
}

@(private)
with_cc :: proc(name: string) -> Codegen_Backend {
	return Codegen_Backend{name = name, language = "c23", compiler = name, lower = lower_to_c, build = build_with_cc}
}

// The text form kept in the cache.
write_fragment :: proc(f: Fragment) -> String {
	b: strings.Builder
	for it in f.items {
		fmt.sbprintf(inout b, "%d %d %d %d %d\n", int(it.section), it.origin, len(it.name), len(it.note), len(it.text))
		strings.write_string(inout b, it.name)
		strings.write_string(inout b, it.note)
		strings.write_string(inout b, it.text)
	}
	return strings.finish(sink b)
}

read_fragment :: proc(text: string) -> (f: Fragment, ok: bool) {
	items: [dynamic]Item
	rest := text
	for rest != "" {
		end := strings.index_byte(rest, '\n')
		if end < 0 { return Fragment{}, false }
		parts := strings.split(rest[:end], " ")
		rest = rest[end+1:]
		if len(parts) != 5 { return Fragment{}, false }
		n: [5]int
		for p, i in parts {
			value, number := strings.parse_int(p)
			if !number { return Fragment{}, false }
			n[i] = value
		}
		if n[0] < 0 || n[0] > int(Section.Foreign) || n[2] < 0 || n[3] < 0 || n[4] < 0 { return Fragment{}, false }
		// One after the other, so that no sum can overflow.
		if n[2] > len(rest) || n[3] > len(rest)-n[2] || n[4] > len(rest)-n[2]-n[3] { return Fragment{}, false }
		note, body, next := n[2], n[2]+n[3], n[2]+n[3]+n[4]
		append(inout items, Item{section = Section(n[0]), origin = n[1], name = String(rest[:note]), note = String(rest[note:body]), text = String(rest[body:next])})
		rest = rest[next:]
	}
	return Fragment{items}, true
}

// The package's home directory as it appears in panic locations: relative to the root, "" or "a/b/".
home_prefix :: proc(t: Tree, p: Package_Id) -> String {
	rel := t.packages[p].rel
	if t.packages[p].dir != t.packages[p].home { rel = strings.trim_suffix(strings.trim_suffix(rel, "src"), "/") }
	if rel == "" { return "" }
	return strings.concatenate({rel, "/"})
}

// Whether a symbol starts at `i`, either by itself or as a part of a composite one. Anywhere else, the same letters
// are the names of packages further down.
@(private="file")
starts_symbol :: proc(text: string, i: int) -> bool {
	if i == 0 { return true }
	x := text[i-1]
	if !(x == '_' || x >= 'a' && x <= 'z' || x >= 'A' && x <= 'Z' || x >= '0' && x <= '9') { return true }
	for word in ([]string{"__of__", "__and__", "__ret__", "__inout__", "__sink__"}) { if strings.has_suffix(text[:i], word) { return true } }
	return false
}

// Replaces every mention of the package's own place in the tree by placeholders. Child packages live
// below it, so their symbols move along; it cannot mention anything else.
unplace_text :: proc(t: Tree, p: Package_Id, text: string) -> String {
	self := strings.concatenate({path_cname(t, p), "__"})
	b: strings.Builder
	at := 0
	for i := 0; i < len(text); {
		switch {
		case strings.has_prefix(text[i:], "'\"'"): i += 3
		case text[i] == '"':
			// What a string literal says is not a mention.
			for i += 1; i < len(text) && text[i] != '"'; i += 1 { if text[i] == '\\' { i += 1 } }
			i += 1
		case strings.has_prefix(text[i:], self) && starts_symbol(text, i):
			strings.write_string(inout b, text[at:i])
			strings.write_string(inout b, SELF)
			strings.write_string(inout b, "__")
			i += len(self)
			at = i
		case: i += 1
		}
	}
	strings.write_string(inout b, text[min(at, len(text)):])
	return strings.finish(sink b)
}

// The inverse, for wherever the package is mounted now.
place_text :: proc(t: Tree, p: Package_Id, text: string) -> String {
	named, _ := strings.replace_all(text, SELF, path_cname(t, p))
	placed, _ := strings.replace_all(named, DIR, quoted(home_prefix(t, p))) // these are all in string literals
	return placed
}
