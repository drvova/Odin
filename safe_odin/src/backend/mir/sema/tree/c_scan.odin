// Just enough reading of vendored C to know which files it includes, which symbols it defines and
// what it calls its types. Everything else about C is left to the C compiler, which checks the
// generated calls against the real declarations.
package tree

import "core:slice"
import "core:strings"

C_Scan :: struct {
	done:    bool,
	procs:   map[string]int,    // functions with a body, and the C source they are in or first included from
	shared:  map[string]bool,   // functions and variables with external linkage
	types:   map[string]string, // struct tags and typedef names, and how C code writes them
	macros:  map[string]bool,
}

// A preprocessing token: a name or number, a string (without its quotes), or one other character.
@(private)
C_Token :: struct {
	kind:       C_Kind,
	text:       string,
	start, end: int, // in the source text
}

@(private)
C_Kind :: enum { Word, String, Char, Header, System_Header, Mark, Directive, Directive_End }

@(private)
is_c_name :: proc(s: string) -> bool {
	return s != "" && (s[0] == '_' || s[0] == '$' || s[0] >= 'a' && s[0] <= 'z' || s[0] >= 'A' && s[0] <= 'Z' || s[0] >= 0x80)
}

// Translation phases 1 to 3 of C: lines are spliced and comments dropped before anything is looked
// at. A directive is its `#`, the tokens after it, and an end mark. What `#if 0` hides is left out.
@(private)
c_tokens :: proc(source: string) -> []C_Token {
	Lexer :: struct {
		text:    []byte, // the source without spliced line ends
		from:    []int,  // where each byte of it came from
		i:       int,
		out:     [dynamic]C_Token,
	}
	push :: proc(l: ^Lexer, kind: C_Kind, start: int, text: string) {
		append(&l.out, C_Token{kind, text, l.from[start], l.from[l.i]})
	}
	until :: proc(l: ^Lexer, close: byte, escapes: bool) -> string {
		start := l.i
		for l.i < len(l.text) && l.text[l.i] != close && l.text[l.i] != '\n' { l.i += 2 if escapes && l.text[l.i] == '\\' else 1 }
		l.i = min(l.i, len(l.text))
		text := string(l.text[start:l.i])
		if l.i < len(l.text) && l.text[l.i] == close { l.i += 1 }
		return text
	}
	text: [dynamic]byte
	from: [dynamic]int
	for i := 3 if strings.has_prefix(source, "\uFEFF") else 0; i < len(source); i += 1 {
		if source[i] == '\\' {
			// Compilers let blanks stand between the backslash and the end of the line.
			end := i+1
			for end < len(source) && (source[end] == ' ' || source[end] == '\t' || source[end] == '\r' || source[end] == '\v' || source[end] == '\f') { end += 1 }
			if end < len(source) && source[end] == '\n' { i = end; continue }
		}
		append(&text, source[i])
		append(&from, i)
	}
	append(&from, len(source))
	l := Lexer{text = text[:], from = from[:]}
	line_start, in_directive := true, false
	hidden := 0 // depth of conditionals below an `#if 0`, itself included
	directive := 0 // index of the directive being read
	for {
		c := l.text[l.i] if l.i < len(l.text) else '\n'
		start := l.i
		switch {
		case c == '\n':
			if in_directive {
				in_directive = false
				words := l.out[directive+1:]
				word := words[0].text if len(words) > 0 else ""
				if hidden > 0 {
					switch word {
					case "if", "ifdef", "ifndef": hidden += 1
					case "endif": hidden -= 1
					case "else", "elif", "elifdef", "elifndef": if hidden == 1 { hidden = 0 }
					}
					if hidden > 0 { resize(&l.out, directive) }
				} else if word == "if" && len(words) == 2 && words[1].text == "0" {
					hidden = 1
				}
				if hidden == 0 || len(l.out) > directive { push(&l, .Directive_End, min(l.i, len(l.text)), "") }
			}
			if l.i >= len(l.text) { return l.out[:] }
			line_start = true
			l.i += 1
			continue
		case c == ' ', c == '\t', c == '\r', c == '\v', c == '\f':
			l.i += 1
			continue
		case c == '/' && l.i+1 < len(l.text) && l.text[l.i+1] == '/':
			for l.i < len(l.text) && l.text[l.i] != '\n' { l.i += 1 }
			continue
		case c == '/' && l.i+1 < len(l.text) && l.text[l.i+1] == '*':
			end := strings.index(string(l.text[l.i+2:]), "*/")
			l.i = len(l.text) if end < 0 else l.i+end+4
			continue
		}
		digraph := c == '%' && l.i+1 < len(l.text) && l.text[l.i+1] == ':'
		n := len(l.out)
		switch {
		case line_start && (c == '#' || digraph):
			l.i += 2 if digraph else 1
			in_directive, directive = true, n
			push(&l, .Directive, start, "#")
		case hidden > 0 && !in_directive:
			l.i += 1
		case (c == '"' || c == '<') && in_directive && takes_header(l.out[directive:]):
			l.i += 1
			name := until(&l, '"' if c == '"' else '>', false)
			push(&l, .Header if c == '"' else .System_Header, start, name)
		case c == '"', c == '\'':
			l.i += 1
			body := until(&l, c, true)
			push(&l, .String if c == '"' else .Char, start, body)
		case is_c_name(string(l.text[l.i:l.i+1])), c >= '0' && c <= '9':
			for l.i < len(l.text) && (is_c_name(string(l.text[l.i:l.i+1])) || l.text[l.i] >= '0' && l.text[l.i] <= '9') { l.i += 1 }
			push(&l, .Word, start, string(l.text[start:l.i]))
		case:
			l.i += 1
			push(&l, .Mark, start, string(l.text[start:l.i]))
		}
		line_start = false
	}
}

// Whether the next token of a directive names a file.
@(private)
takes_header :: proc(so_far: []C_Token) -> bool {
	n := len(so_far)
	last := so_far[n-1].text
	if n == 2 { return reads_file(last) }
	return n > 2 && last == "(" && (so_far[n-2].text == "__has_include" || so_far[n-2].text == "__has_embed" || so_far[n-2].text == "__has_include_next")
}

@(private)
reads_file :: proc(directive: string) -> bool {
	return directive == "include" || directive == "include_next" || directive == "import" || directive == "embed"
}

@(private)
C_Include :: struct {
	name:   C_Token,
	embeds: bool,
	tests:  bool, // `__has_include`: only asks whether the file exists
	opaque: bool, // the name is not written out
}

@(private)
c_includes :: proc(tokens: []C_Token) -> []C_Include {
	out: [dynamic]C_Include
	for i := 0; i < len(tokens); i += 1 {
		if tokens[i].kind != .Directive { continue }
		end := i
		for tokens[end].kind != .Directive_End { end += 1 }
		line := tokens[i+1:end]
		i = end
		if len(line) > 1 && reads_file(line[0].text) {
			append(&out, C_Include{name = line[1], embeds = line[0].text == "embed", opaque = line[1].kind != .Header && line[1].kind != .System_Header})
			continue
		}
		for t, k in line {
			if t.kind == .Header || t.kind == .System_Header { append(&out, C_Include{name = t, tests = true}) }
			if strings.has_prefix(t.text, "__has_include") || t.text == "__has_embed" {
				named := k+2 < len(line) && (line[k+2].kind == .Header || line[k+2].kind == .System_Header)
				tested_itself := k == 0 || line[0].text == "ifdef" || line[0].text == "ifndef" || line[k-1].text == "defined" || k > 1 && line[k-2].text == "defined"
				if !named && !tested_itself { append(&out, C_Include{name = t, tests = true, opaque = true}) }
			}
		}
	}
	return out[:]
}

// The first string that makes the assembler read a file.
@(private)
c_assembler_include :: proc(tokens: []C_Token) -> (at: C_Token, found: bool) {
	joined := strings.builder_make()
	for t, i in tokens {
		if t.kind == .String {
			if i == 0 || tokens[i-1].kind != .String { strings.builder_reset(&joined); at = t }
			strings.write_string(&joined, t.text)
			s := strings.to_string(joined)
			if strings.contains(s, ".incbin") || strings.contains(s, ".include") { return at, true }
		}
	}
	return {}, false
}

@(private)
scan_c :: proc(p: ^Package) -> ^C_Scan {
	if p.c_scan.done { return &p.c_scan }
	p.c_scan.done = true
	for f in p.c_files { scan_c_file(&p.c_scan, c_tokens(f.text), f.source) }
	for name in p.c_scan.macros { delete_key(&p.c_scan.shared, name) }
	return &p.c_scan
}

@(private)
scan_c_file :: proc(s: ^C_Scan, all: []C_Token, source: int) {
	// One declaration at a time: its tokens outside of any braces.
	head: [dynamic]string
	branches: [dynamic]int // depth of the braces at each enclosing `#if`
	depth, parens := 0, 0
	skipping := false // inside a body, or anything else in braces
	for i := 0; i < len(all); i += 1 {
		t := all[i]
		if t.kind == .Directive {
			word, name := all[i+1].text, all[i+2].text if i+2 < len(all) else ""
			switch word {
			case "if", "ifdef", "ifndef": append(&branches, depth)
			case "else", "elif", "elifdef", "elifndef": if len(branches) > 0 { depth = branches[len(branches)-1] }
			case "endif": if len(branches) > 0 { pop(&branches) }
			case "define": s.macros[name] = true
			}
			for all[i].kind != .Directive_End { i += 1 }
			skipping = depth > 0
			continue
		}
		mark := t.kind == .Mark
		switch {
		case mark && t.text == "{":
			// `extern "C" {` only surrounds declarations.
			if n := len(head); depth == 0 && n > 0 && head[n-1] == "\"" { clear(&head); continue }
			if depth == 0 {
				if name := function_name(head[:]); name != "" {
					if name not_in s.procs { s.procs[name] = source }
					if !has_word(head[:], "static") && (!has_inline(head[:]) || has_word(head[:], "extern")) { s.shared[name] = true }
				}
			}
			if n := len(head); n > 1 && (head[n-2] == "struct" || head[n-2] == "union") {
				s.types[head[n-1]] = strings.concatenate({head[n-2], " ", head[n-1]})
			}
			// Nested structs are declared too, so what is inside one goes on being read there.
			depth += 1
			skipping = true
			if depth == 1 { append(&head, "{") }
		case mark && t.text == "}":
			if depth > 0 { depth -= 1 }
			skipping = depth > 0
			if depth == 0 && len(head) > 0 && function_name(head[:len(head)-1]) != "" { clear(&head) }
		case mark && t.text == ";" && depth == 0 && parens == 0:
			declared(s, head[:])
			clear(&head)
		case skipping:
			if (t.text == "struct" || t.text == "union") && i+2 < len(all) && all[i+2].kind == .Mark && all[i+2].text == "{" && t.text == "struct" {
				if all[i+1].text not_in s.types { s.types[all[i+1].text] = strings.concatenate({"struct ", all[i+1].text}) }
			}
		case:
			if mark && t.text == "(" { parens += 1 }
			if mark && t.text == ")" && parens > 0 { parens -= 1 }
			append(&head, t.text if t.kind == .Word || t.kind == .Mark else "\"")
		}
	}
}

// The function whose body follows `head`.
@(private)
function_name :: proc(head: []string) -> string {
	parens := 0
	name := ""
	for t, i in head {
		switch t {
		case "(":
			if parens == 0 && i > 0 && is_c_name(head[i-1]) {
				switch head[i-1] {
				case "__attribute__", "__attribute", "__declspec", "__asm__", "asm", "__asm", "alignas", "_Alignas", "typeof", "__typeof__", "typeof_unqual", "_BitInt":
				case: name = head[i-1]
				}
			}
			parens += 1
		case ")": parens -= 1
		case "typedef", "=", "enum", "{": if parens == 0 { return "" }
		}
	}
	return name
}

@(private)
has_inline :: proc(head: []string) -> bool {
	return has_word(head, "inline") || has_word(head, "__inline") || has_word(head, "__inline__")
}

@(private)
has_word :: proc(head: []string, word: string) -> bool {
	for t in head { if t == word { return true } }
	return false
}

// A declaration that ends in `;`: a type gets its name, a variable its storage.
@(private)
declared :: proc(s: ^C_Scan, head: []string) {
	if len(head) == 0 { return }
	is_type := has_word(head, "typedef")
	if !is_type && (has_word(head, "static") || has_word(head, "constexpr") || has_word(head, "extern") && !has_word(head, "=")) { return }
	parens, value := 0, false
	for t, i in head {
		next := head[i+1] if i+1 < len(head) else ";"
		switch t {
		case "(", "[": parens += 1; continue
		case ")", "]": parens -= 1; continue
		case "=": value ||= parens == 0; continue
		case ",": if parens == 0 { value = false }; continue
		}
		if parens != 0 || value || i == 0 || !is_c_name(t) { continue }
		if prev := head[i-1]; !is_c_name(prev) && prev != "*" && prev != "," && prev != "{" && prev != ")" && prev != "]" { continue }
		switch head[i-1] { case "struct", "union", "enum", "goto": continue }
		if next != ";" && next != "," && next != "=" && next != "[" { continue }
		if is_type {
			if t not_in s.types { s.types[t] = t }
		} else {
			s.shared[t] = true
		}
	}
}

// The index of the C source of `p` that defines the function `name`, or -1.
c_source_of :: proc(p: ^Package, name: string) -> int {
	return scan_c(p).procs[name] or_else -1
}

// The symbols the C sources of `p` would otherwise share with every other package's, sorted.
c_shared :: proc(p: ^Package) -> []string {
	out: [dynamic]string
	for name in scan_c(p).shared { append(&out, name) }
	slice.sort(out[:])
	return out[:]
}

// How the C sources of `p` spell the type that is called `name` here: the same name, or the only one
// that differs in nothing but case and underscores. "" if there is none.
c_type_of :: proc(p: ^Package, name: string) -> string {
	plain :: proc(s: string) -> string {
		t, _ := strings.remove_all(s, "_")
		return strings.to_lower(t)
	}
	s := scan_c(p)
	if t, ok := s.types[name]; ok { return t }
	found := ""
	for other, t in s.types {
		if plain(other) != plain(name) { continue }
		if found != "" && found != t { return "" }
		found = t
	}
	return found
}
