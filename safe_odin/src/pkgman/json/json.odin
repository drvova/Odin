// JSON (RFC 8259), read strictly: what a server sends is either all right or refused.
package json

import "std:strings"

// Zero stands for "not there".
Value_Id :: distinct u32

Kind :: enum u8 { Missing, Null, False, True, Number, String, Array, Object }

@(private)
Value :: struct {
	kind:        Kind,
	from, to:    int, // the text of a string or number, in `Document.text`
	name, until: int, // the same for the name of a member
	first, next: Value_Id,
}

Document :: struct {
	values: [dynamic]Value,
	text:   [dynamic]u8,
	root:   Value_Id,
}

@(private)
MAX_DEPTH :: 64

@(private)
Reader :: struct {
	src: string,
	at:  int,
	doc: Document,
}

// False if `src` is anything but one value.
parse :: proc(src: string) -> (doc: Document, ok: bool) {
	r := Reader{src = src}
	append(inout r.doc.values, Value{})
	root, read := parse_value(inout r, 0)
	skip_space(inout r)
	r.doc.root = root
	return r.doc, read && r.at == len(src)
}

kind :: proc(d: Document, v: Value_Id) -> Kind { return d.values[v].kind }

// What a string says, or how a number is written. Else "".
text :: proc(d: Document, v: Value_Id) -> string { return strings.from_bytes(d.text[d.values[v].from:d.values[v].to]) }

// The first element or member, and the one after another. Zero if there is none.
first :: proc(d: Document, v: Value_Id) -> Value_Id { return d.values[v].first }
next  :: proc(d: Document, v: Value_Id) -> Value_Id { return d.values[v].next }

member :: proc(d: Document, object: Value_Id, name: string) -> Value_Id {
	if d.values[object].kind != .Object { return 0 }
	for v := d.values[object].first; v != 0; v = d.values[v].next {
		if strings.from_bytes(d.text[d.values[v].name:d.values[v].until]) == name { return v }
	}
	return 0
}

// The member if it is a string.
member_text :: proc(d: Document, object: Value_Id, name: string) -> (value: string, ok: bool) {
	v := member(d, object, name)
	return text(d, v), d.values[v].kind == .String
}

quote :: proc(s: string) -> String {
	b := strings.builder_make()
	strings.write_byte(inout b, '"')
	digits := "0123456789abcdef"
	for i in 0..<len(s) {
		switch s[i] {
		case '"', '\\':
			strings.write_byte(inout b, '\\')
			strings.write_byte(inout b, s[i])
		case 0..=0x1f, 0x7f:
			strings.write_string(inout b, "\\u00")
			strings.write_byte(inout b, digits[int(s[i]>>4)])
			strings.write_byte(inout b, digits[int(s[i]&15)])
		case: strings.write_byte(inout b, s[i])
		}
	}
	strings.write_byte(inout b, '"')
	return strings.finish(sink b)
}

@(private)
peek :: proc(r: Reader) -> u8 { return r.src[r.at] if r.at < len(r.src) else 0 }

@(private)
eat :: proc(inout r: Reader, c: u8) -> bool {
	if r.at >= len(r.src) || r.src[r.at] != c { return false }
	r.at += 1
	return true
}

@(private)
skip_space :: proc(inout r: Reader) {
	for r.at < len(r.src) && (r.src[r.at] == ' ' || r.src[r.at] == '\t' || r.src[r.at] == '\n' || r.src[r.at] == '\r') { r.at += 1 }
}

@(private)
add :: proc(inout r: Reader, v: Value) -> Value_Id {
	append(inout r.doc.values, v)
	return Value_Id(len(r.doc.values) - 1)
}

@(private)
parse_value :: proc(inout r: Reader, depth: int) -> (v: Value_Id, ok: bool) {
	if depth > MAX_DEPTH { return 0, false }
	skip_space(inout r)
	switch peek(r) {
	case '{', '[': return parse_list(inout r, depth)
	case '"':
		from, to, read := parse_string(inout r)
		return add(inout r, Value{kind = .String, from = from, to = to}), read
	case '-', '0'..='9': return parse_number(inout r)
	case 'n':            return parse_word(inout r, "null", .Null)
	case 't':            return parse_word(inout r, "true", .True)
	case 'f':            return parse_word(inout r, "false", .False)
	}
	return 0, false
}

@(private)
parse_word :: proc(inout r: Reader, word: string, k: Kind) -> (v: Value_Id, ok: bool) {
	if !strings.has_prefix(r.src[r.at:], word) { return 0, false }
	r.at += len(word)
	return add(inout r, Value{kind = k}), true
}

@(private)
parse_list :: proc(inout r: Reader, depth: int) -> (v: Value_Id, ok: bool) {
	is_object := peek(r) == '{'
	close: u8 = '}' if is_object else ']'
	r.at += 1
	list := add(inout r, Value{kind = .Object if is_object else .Array})
	last := Value_Id(0)
	names: map[String]bool
	skip_space(inout r)
	if eat(inout r, close) { return list, true }
	for {
		name, until := 0, 0
		if is_object {
			skip_space(inout r)
			if peek(r) != '"' { return 0, false }
			from, to, read := parse_string(inout r)
			if !read { return 0, false }
			name, until = from, to
			// Two members of one name mean one thing here and another thing elsewhere.
			key := strings.copy_of(strings.from_bytes(r.doc.text[name:until]))
			if names[key] { return 0, false }
			names[key] = true
			skip_space(inout r)
			if !eat(inout r, ':') { return 0, false }
		}
		item, read := parse_value(inout r, depth+1)
		if !read { return 0, false }
		r.doc.values[item].name = name
		r.doc.values[item].until = until
		if last == 0 { r.doc.values[list].first = item } else { r.doc.values[last].next = item }
		last = item
		skip_space(inout r)
		if eat(inout r, close) { return list, true }
		if !eat(inout r, ',') { return 0, false }
	}
}

@(private)
digits :: proc(inout r: Reader) -> bool {
	from := r.at
	for peek(r) >= '0' && peek(r) <= '9' { r.at += 1 }
	return r.at > from
}

@(private)
parse_number :: proc(inout r: Reader) -> (v: Value_Id, ok: bool) {
	start := r.at
	eat(inout r, '-')
	if !eat(inout r, '0') && !digits(inout r) { return 0, false }
	if eat(inout r, '.') && !digits(inout r) { return 0, false }
	if eat(inout r, 'e') || eat(inout r, 'E') {
		if !eat(inout r, '+') { eat(inout r, '-') }
		if !digits(inout r) { return 0, false }
	}
	from := len(r.doc.text)
	for i in start..<r.at { append(inout r.doc.text, r.src[i]) }
	return add(inout r, Value{kind = .Number, from = from, to = len(r.doc.text)}), true
}

// Adds what it says to `doc.text`.
@(private)
parse_string :: proc(inout r: Reader) -> (from, to: int, ok: bool) {
	start := len(r.doc.text)
	r.at += 1
	for r.at < len(r.src) {
		c := r.src[r.at]
		switch {
		case c == '"':
			r.at += 1
			return start, len(r.doc.text), true
		case c < 0x20: return 0, 0, false
		case c == '\\':
			r.at += 1
			if !parse_escape(inout r) { return 0, 0, false }
		case c < 0x80:
			append(inout r.doc.text, c)
			r.at += 1
		case:
			_, size := strings.decode_rune(r.src[r.at:])
			if size < 2 { return 0, 0, false } // no UTF-8
			for i in 0..<size { append(inout r.doc.text, r.src[r.at+i]) }
			r.at += size
		}
	}
	return 0, 0, false
}

@(private)
parse_escape :: proc(inout r: Reader) -> bool {
	c := peek(r)
	r.at += 1
	switch c {
	case '"', '\\', '/': append(inout r.doc.text, c)
	case 'b':            append(inout r.doc.text, 8)
	case 'f':            append(inout r.doc.text, 12)
	case 'n':            append(inout r.doc.text, '\n')
	case 'r':            append(inout r.doc.text, '\r')
	case 't':            append(inout r.doc.text, '\t')
	case 'u':
		x, ok := parse_unit(inout r)
		if !ok || x >= 0xdc00 && x < 0xe000 { return false }
		if x >= 0xd800 && x < 0xdc00 {
			if !eat(inout r, '\\') || !eat(inout r, 'u') { return false }
			low, read := parse_unit(inout r)
			if !read || low < 0xdc00 || low >= 0xe000 { return false }
			x = 0x10000 + (x-0xd800)<<10 + (low - 0xdc00)
		}
		b := strings.builder_make()
		strings.write_rune(inout b, rune(x))
		encoded := strings.finish(sink b)
		for i in 0..<len(encoded) { append(inout r.doc.text, encoded[i]) }
	case: return false
	}
	return true
}

@(private)
parse_unit :: proc(inout r: Reader) -> (x: int, ok: bool) {
	value := 0
	for _ in 0..<4 {
		c := peek(r)
		switch c {
		case '0'..='9': value = value*16 + int(c-'0')
		case 'a'..='f': value = value*16 + int(c-'a') + 10
		case 'A'..='F': value = value*16 + int(c-'A') + 10
		case:           return 0, false
		}
		r.at += 1
	}
	return value, true
}
