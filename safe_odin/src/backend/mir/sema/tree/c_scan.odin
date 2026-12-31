// Just enough reading of vendored C to know which files it includes, which symbols it defines and
// what it calls its types. Everything else about C is left to the C compiler, which checks the
// generated calls against the real declarations.
package tree

import "std:strings"

C_Scan :: struct {
	procs:  map[string]int,    // functions with a body, and the C source they are in or first included from
	shared: map[string]bool,   // functions and variables with external linkage, unless they are macros too
	types:  map[string]string, // struct tags and typedef names, and how C code writes them
	macros: map[string]bool,
}

// A preprocessing token: a name or number, a string (without its quotes), or one other character.
@(private)
C_Token :: struct {
	kind:       C_Kind,
	text:       string, // lasts until the program ends
	start, end: int,    // in the source text
}

@(private)
C_Kind :: enum { Word, String, Char, Header, System_Header, Mark, Directive, Directive_End }

@(private)
is_c_letter :: proc(c: u8) -> bool { return c == '_' || c == '$' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= 0x80 }

@(private)
is_c_name :: proc(s: string) -> bool { return s != "" && is_c_letter(s[0]) }

@(private="file")
is_digit :: proc(c: u8) -> bool { return c >= '0' && c <= '9' }

@(private="file")
is_blank :: proc(c: u8) -> bool { return c == ' ' || c == '\t' || c == '\r' || c == '\v' || c == '\f' }

@(private="file")
Lexer :: struct {
	text: string,       // the source without spliced line ends
	from: [dynamic]int, // where each byte of it came from
	i:    int,
	out:  [dynamic]C_Token,
}

@(private="file")
push :: proc(inout l: Lexer, kind: C_Kind, start: int, text: string) {
	append(inout l.out, C_Token{kind, text, l.from[start], l.from[l.i]})
}

@(private="file")
until :: proc(inout l: Lexer, close: u8, escapes: bool) -> string {
	start := l.i
	for l.i < len(l.text) && l.text[l.i] != close && l.text[l.i] != '\n' { l.i += 2 if escapes && l.text[l.i] == '\\' else 1 }
	l.i = min(l.i, len(l.text))
	text := l.text[start:l.i]
	if l.i < len(l.text) && l.text[l.i] == close { l.i += 1 }
	return text
}

@(private="file")
splice :: proc(source: string) -> Lexer {
	text: strings.Builder
	from: [dynamic]int
	for i := 3 if strings.has_prefix(source, "\uFEFF") else 0; i < len(source); i += 1 {
		if source[i] == '\\' {
			// Compilers let blanks stand between the backslash and the end of the line.
			end := i + 1
			for end < len(source) && is_blank(source[end]) { end += 1 }
			if end < len(source) && source[end] == '\n' { i = end; continue }
		}
		strings.write_byte(inout text, source[i])
		append(inout from, i)
	}
	append(inout from, len(source))
	return Lexer{text = strings.leak(strings.finish(sink text)), from = from}
}

// Translation phases 1 to 3 of C: lines are spliced and comments dropped before anything is looked
// at. A directive is its `#`, the tokens after it, and an end mark. What `#if 0` hides is left out.
@(private)
c_tokens :: proc(source: string) -> [dynamic]C_Token {
	l := splice(source)
	line_start, in_directive := true, false
	hidden := 0    // depth of conditionals below an `#if 0`, itself included
	directive := 0 // index of the directive being read
	for {
		c := l.text[l.i] if l.i < len(l.text) else u8('\n')
		after := l.text[l.i+1] if l.i+1 < len(l.text) else u8('\n')
		start := l.i
		switch {
		case c == '\n':
			if in_directive {
				in_directive = false
				count := len(l.out) - directive - 1
				word := l.out[directive+1].text if count > 0 else ""
				if hidden > 0 {
					switch word {
					case "if", "ifdef", "ifndef": hidden += 1
					case "endif": hidden -= 1
					case "else", "elif", "elifdef", "elifndef": if hidden == 1 { hidden = 0 }
					}
					if hidden > 0 { for len(l.out) > directive { pop(inout l.out) } }
				} else if word == "if" && count == 2 && l.out[directive+2].text == "0" {
					hidden = 1
				}
				if hidden == 0 || len(l.out) > directive { push(inout l, .Directive_End, min(l.i, len(l.text)), "") }
			}
			if l.i >= len(l.text) { return l.out }
			line_start = true
			l.i += 1
			continue
		case is_blank(c):
			l.i += 1
			continue
		case c == '/' && after == '/':
			for l.i < len(l.text) && l.text[l.i] != '\n' { l.i += 1 }
			continue
		case c == '/' && after == '*':
			end := strings.index(l.text[l.i+2:], "*/")
			l.i = len(l.text) if end < 0 else l.i+end+4
			continue
		}
		digraph := c == '%' && after == ':'
		n := len(l.out)
		switch {
		case line_start && (c == '#' || digraph):
			l.i += 2 if digraph else 1
			in_directive, directive = true, n
			push(inout l, .Directive, start, "#")
		case hidden > 0 && !in_directive:
			l.i += 1
		case (c == '"' || c == '<') && in_directive && takes_header(l.out[directive:]):
			l.i += 1
			name := until(inout l, '"' if c == '"' else '>', false)
			push(inout l, .Header if c == '"' else .System_Header, start, name)
		case c == '"', c == '\'':
			l.i += 1
			body := until(inout l, c, true)
			push(inout l, .String if c == '"' else .Char, start, body)
		case is_c_letter(c), is_digit(c):
			for l.i < len(l.text) && (is_c_letter(l.text[l.i]) || is_digit(l.text[l.i])) { l.i += 1 }
			push(inout l, .Word, start, l.text[start:l.i])
		case:
			l.i += 1
			push(inout l, .Mark, start, l.text[start:l.i])
		}
		line_start = false
	}
}

// Whether the next token of a directive names a file.
@(private="file")
takes_header :: proc(so_far: []C_Token) -> bool {
	n := len(so_far)
	last := so_far[n-1].text
	if n == 2 { return reads_file(last) }
	return n > 2 && last == "(" && (so_far[n-2].text == "__has_include" || so_far[n-2].text == "__has_embed" || so_far[n-2].text == "__has_include_next")
}

@(private="file")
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
c_includes :: proc(tokens: []C_Token) -> [dynamic]C_Include {
	out: [dynamic]C_Include
	for i := 0; i < len(tokens); i += 1 {
		if tokens[i].kind != .Directive { continue }
		end := i
		for tokens[end].kind != .Directive_End { end += 1 }
		line := tokens[i+1:end]
		i = end
		if len(line) > 1 && reads_file(line[0].text) {
			append(inout out, C_Include{name = line[1], embeds = line[0].text == "embed", opaque = line[1].kind != .Header && line[1].kind != .System_Header})
			continue
		}
		for t, k in line {
			if t.kind == .Header || t.kind == .System_Header { append(inout out, C_Include{name = t, tests = true}) }
			if strings.has_prefix(t.text, "__has_include") || t.text == "__has_embed" {
				named := k+2 < len(line) && (line[k+2].kind == .Header || line[k+2].kind == .System_Header)
				tested_itself := k == 0 || line[0].text == "ifdef" || line[0].text == "ifndef" || line[k-1].text == "defined" || k > 1 && line[k-2].text == "defined"
				if !named && !tested_itself { append(inout out, C_Include{name = t, tests = true, opaque = true}) }
			}
		}
	}
	return out
}

// The first place that makes the assembler read a file: in a string, however it is spelled, or about to be made into one by a macro.
// Assembly that puts the word together itself is not found. C code can read any file once it runs, too.
@(private)
c_assembler_include :: proc(tokens: []C_Token) -> (at: C_Token, found: bool) {
	first: C_Token
	joined: strings.Builder
	for t, i in tokens {
		if t.kind == .Word && i > 0 && tokens[i-1].kind == .Mark && tokens[i-1].text == "." && i+1 < len(tokens) && (tokens[i+1].kind == .String || tokens[i+1].kind == .Word) {
			// What follows the member of a struct is neither a string nor a name.
			if word := strings.to_lower(t.text); word == "incbin" || word == "include" { return t, true }
		}
		if t.kind != .String { continue }
		if i == 0 || tokens[i-1].kind != .String {
			joined = strings.Builder{}
			first = t
		}
		unescape(inout joined, t.text)
		if has_file_directive(strings.to_lower(strings.to_string(joined))) { return first, true }
	}
	return C_Token{}, false
}

// Whether there is `.incbin` or `.include` in a text in lower case, with the start of a file name after it, or nothing.
@(private="file")
has_file_directive :: proc(s: string) -> bool {
	for i in 0..<len(s) {
		if s[i] != '.' || i > 0 && (is_c_letter(s[i-1]) || is_digit(s[i-1])) { continue }
		rest := s[i+1:]
		if strings.has_prefix(rest, "incbin") { rest = rest[6:] } else if strings.has_prefix(rest, "include") { rest = rest[7:] } else { continue }
		if rest != "" && (is_c_letter(rest[0]) || is_digit(rest[0])) { continue }
		rest = strings.trim_space(rest)
		if rest == "" { return true }
		switch rest[0] {
		case '"', '\\', '%', '/', '#': return true
		}
	}
	return false
}

// What a string literal says, as far as it is ASCII.
@(private="file")
unescape :: proc(inout b: strings.Builder, s: string) {
	digit :: proc(c: u8) -> int {
		switch c {
		case '0'..='9': return int(c - '0')
		case 'a'..='f': return int(c-'a') + 10
		case 'A'..='F': return int(c-'A') + 10
		}
		return 16
	}
	for i := 0; i < len(s); {
		if s[i] != '\\' || i+1 >= len(s) {
			strings.write_byte(inout b, s[i])
			i += 1
			continue
		}
		c := s[i+1]
		i += 2
		value, base, most := 0, 0, 0
		switch c {
		case '0'..='7': value, base, most = int(c-'0'), 8, 2
		case 'x':       base, most = 16, len(s)
		case 'u':       base, most = 16, 4
		case 'U':       base, most = 16, 8
		case 'o', 'N':  base, most = 16, 0
		}
		if base == 0 || c == 'o' || c == 'N' {
			// `\n` and the like are no part of a word, and C23's `\o{...}` and `\N{...}` are not in any string that a compiler takes in `asm`.
			strings.write_byte(inout b, c if c == '"' || c == '\\' else ' ')
			continue
		}
		braces := base == 16 && i < len(s) && s[i] == '{'
		if braces { i, most = i+1, len(s) }
		for n := 0; n < most && i < len(s) && digit(s[i]) < base; n += 1 {
			value = (value*base + digit(s[i])) & 0xffffff
			i += 1
		}
		if braces && i < len(s) && s[i] == '}' { i += 1 }
		strings.write_byte(inout b, u8(value) if value < 0x80 else '?')
	}
}

// Takes note of what a file declares, which C source number `source` is or includes.
@(private)
scan_c :: proc(inout s: C_Scan, all: []C_Token, source: int) {
	// One declaration at a time: its tokens outside of any braces.
	head: [dynamic]string
	branches: [dynamic]int // depth of the braces at each enclosing `#if`
	depth, parens := 0, 0
	skipping := false // inside a body, or anything else in braces
	for i := 0; i < len(all); i += 1 {
		t := all[i]
		if t.kind == .Directive {
			switch all[i+1].text {
			case "if", "ifdef", "ifndef": append(inout branches, depth)
			case "else", "elif", "elifdef", "elifndef": if len(branches) > 0 { depth = branches[len(branches)-1] }
			case "endif":  if len(branches) > 0 { pop(inout branches) }
			case "define": s.macros[all[i+2].text if i+2 < len(all) else ""] = true
			}
			for all[i].kind != .Directive_End { i += 1 }
			skipping = depth > 0
			continue
		}
		mark := t.kind == .Mark
		n := len(head)
		switch {
		case mark && t.text == "{":
			// `extern "C" {` only surrounds declarations.
			if depth == 0 && n > 0 && head[n-1] == "\"" { clear(inout head); continue }
			if depth == 0 {
				if name := function_name(head[:]); name != "" {
					if name not_in s.procs { s.procs[name] = source }
					if !has_word(head[:], "static") && (!has_inline(head[:]) || has_word(head[:], "extern")) { s.shared[name] = true }
				}
			}
			if n > 1 && (head[n-2] == "struct" || head[n-2] == "union") {
				s.types[head[n-1]] = strings.leak(strings.concatenate({head[n-2], " ", head[n-1]}))
			}
			// Nested structs are declared too, so what is inside one goes on being read there.
			depth += 1
			skipping = true
			if depth == 1 { append(inout head, "{") }
		case mark && t.text == "}":
			if depth > 0 { depth -= 1 }
			skipping = depth > 0
			if depth == 0 && n > 0 && function_name(head[:n-1]) != "" { clear(inout head) }
		case mark && t.text == ";" && depth == 0 && parens == 0:
			declared(inout s, head[:])
			clear(inout head)
		case skipping:
			if t.text == "struct" && i+2 < len(all) && all[i+2].kind == .Mark && all[i+2].text == "{" {
				tag := all[i+1].text
				if tag not_in s.types { s.types[tag] = strings.leak(strings.concatenate({"struct ", tag})) }
			}
		case:
			if mark && t.text == "(" { parens += 1 }
			if mark && t.text == ")" && parens > 0 { parens -= 1 }
			append(inout head, t.text if t.kind == .Word || t.kind == .Mark else "\"")
		}
	}
}

// The function whose body follows `head`.
@(private="file")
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

@(private="file")
has_inline :: proc(head: []string) -> bool {
	return has_word(head, "inline") || has_word(head, "__inline") || has_word(head, "__inline__")
}

@(private="file")
has_word :: proc(head: []string, word: string) -> bool {
	for t in head { if t == word { return true } }
	return false
}

// A declaration that ends in `;`: a type gets its name, a variable its storage.
@(private="file")
declared :: proc(inout s: C_Scan, head: []string) {
	if len(head) == 0 { return }
	is_type := has_word(head, "typedef")
	if !is_type && (has_word(head, "static") || has_word(head, "constexpr") || has_word(head, "extern") && !has_word(head, "=")) { return }
	parens, value := 0, false
	for t, i in head {
		next := head[i+1] if i+1 < len(head) else ";"
		switch t {
		case "(", "[": parens += 1; continue
		case ")", "]": parens -= 1; continue
		case "=":      value ||= parens == 0; continue
		case ",":
			if parens == 0 { value = false }
			continue
		}
		if parens != 0 || value || i == 0 || !is_c_name(t) { continue }
		prev := head[i-1]
		if !is_c_name(prev) && prev != "*" && prev != "," && prev != "{" && prev != ")" && prev != "]" { continue }
		if prev == "struct" || prev == "union" || prev == "enum" || prev == "goto" { continue }
		if next != ";" && next != "," && next != "=" && next != "[" { continue }
		if is_type {
			if t not_in s.types { s.types[t] = t }
		} else {
			s.shared[t] = true
		}
	}
}

// The index of the C source of `p` that defines the function `name`, or -1.
c_source_of :: proc(t: Tree, p: Package_Id, name: string) -> int {
	source, ok := t.packages[p].c_scan.procs[name]
	return source if ok else -1
}

// The symbols the C sources of `p` would otherwise share with every other package's, sorted.
c_shared :: proc(t: Tree, p: Package_Id) -> [dynamic]string {
	out: [dynamic]string
	for name in t.packages[p].c_scan.shared { if name not_in t.packages[p].c_scan.macros { append(inout out, name) } }
	for i := len(out)/2 - 1; i >= 0; i -= 1 { sift(inout out, i, len(out)) }
	for end := len(out) - 1; end > 0; end -= 1 {
		out[0], out[end] = out[end], out[0]
		sift(inout out, 0, end)
	}
	return out
}

// Heap sort: lets the entry at `from` sink to where it belongs.
@(private="file")
sift :: proc(inout list: [dynamic]string, from, end: int) {
	for at := from; 2*at+1 < end; {
		child := 2*at + 1
		if child+1 < end && list[child] < list[child+1] { child += 1 }
		if list[at] >= list[child] { return }
		list[at], list[child] = list[child], list[at]
		at = child
	}
}

// How the C sources of `p` spell the type that is called `name` here: the same name, or the only one
// that differs in nothing but case and underscores. "" if there is none.
c_type_of :: proc(t: Tree, p: Package_Id, name: string) -> string {
	if spelled, ok := t.packages[p].c_scan.types[name]; ok { return spelled }
	wanted := plain(name)
	found := ""
	for other, spelled in t.packages[p].c_scan.types {
		if plain(other) != wanted { continue }
		if found != "" && found != spelled { return "" }
		found = spelled
	}
	return found
}

@(private="file")
plain :: proc(s: string) -> String {
	t, _ := strings.replace_all(s, "_", "")
	return strings.to_lower(t)
}
