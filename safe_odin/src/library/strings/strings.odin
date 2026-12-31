// Text. A `string` is a view: it borrows bytes that something else owns, or that are part of the
// program. A `String` owns its text and frees it at the end of its scope; wherever a `string` is
// expected, it lends a view of itself. To put something together, collect it in a `Builder`.
package strings

foreign import libc "system:c"
@(private)
foreign libc {
	memcpy :: proc(to, from: rawptr, size: uint) -> rawptr ---
	// The compiler's own runtime.
	odin_leak :: proc(data: rawptr) ---
}

from_bytes :: proc(bytes: []u8) -> string { return string(bytes) }

to_bytes :: proc(s: string) -> [dynamic]u8 {
	out := make([dynamic]u8, len(s))
	if len(s) > 0 { unsafe { memcpy(raw_data(out), raw_data(s), uint(len(s))) } }
	return out
}

// A copy that belongs to the caller.
copy_of :: proc(s: string) -> String { return String(s) }

// Text from elsewhere, to be shown: a `?` stands for every character that would do something to a terminal, change the
// direction of the text around it, or not be seen. Tabs and line breaks stay.
printable :: proc(s: string) -> String {
	b := builder_make()
	for at := 0; at < len(s); {
		r, size := decode_rune(s[at:])
		at += size
		hidden := r < 0x20 && r != '\n' && r != '\t' || r >= 0x7f && r < 0xa0 || r == 0x61c || r >= 0x200b && r <= 0x200f || r >= 0x2028 && r <= 0x202e || r >= 0x2060 && r <= 0x206f || r == 0xfeff
		write_rune(inout b, '?' if hidden else r)
	}
	return finish(sink b)
}

// The same text for the rest of the program's life, for tables that are never taken down. Its memory
// is given up for good; do not do this over and over.
leak :: proc(sink s: String) -> string {
	view := ""
	unsafe {
		data, n := raw_data(s), len(s)
		if n > 0 { view = string(data[:n]) }
		keep := new(String)
		keep^ = s
		odin_leak(data)
		odin_leak(keep)
	}
	return view
}

// Building.

Builder :: struct { buf: [dynamic]u8 }

builder_make :: proc() -> Builder { return Builder{} }

write_string :: proc(inout b: Builder, s: string) {
	n := len(s)
	if n == 0 { return }
	at := len(b.buf)
	reserve(inout b, n)
	unsafe { memcpy(raw_data(b.buf[at:]), raw_data(s), uint(n)) }
}

write_bytes :: proc(inout b: Builder, bytes: []u8) {
	n := len(bytes)
	if n == 0 { return }
	at := len(b.buf)
	reserve(inout b, n)
	unsafe { memcpy(raw_data(b.buf[at:]), raw_data(bytes), uint(n)) }
}

write_byte :: proc(inout b: Builder, x: u8) { append(inout b.buf, x) }

write_rune :: proc(inout b: Builder, r: rune) {
	x := u32(r)
	if x > 0x10ffff || x >= 0xd800 && x < 0xe000 { x = 0xfffd }
	switch {
	case x < 0x80:    append(inout b.buf, u8(x))
	case x < 0x800:   append(inout b.buf, u8(0xc0|x>>6), u8(0x80|x&0x3f))
	case x < 0x10000: append(inout b.buf, u8(0xe0|x>>12), u8(0x80|x>>6&0x3f), u8(0x80|x&0x3f))
	case:             append(inout b.buf, u8(0xf0|x>>18), u8(0x80|x>>12&0x3f), u8(0x80|x>>6&0x3f), u8(0x80|x&0x3f))
	}
}

// What is in it so far, and the finished text itself, without copying either.
to_string :: proc(b: Builder) -> string { return string(b.buf[:]) }
finish    :: proc(sink b: Builder) -> String { return String(sink b.buf) }

// `n` more bytes at the end, for the caller to fill.
@(private)
reserve :: proc(inout b: Builder, n: int) {
	if len(b.buf)+n > cap(b.buf) {
		larger := make([dynamic]u8, len(b.buf), max(max(len(b.buf)+n, 2*cap(b.buf)), 16))
		if len(b.buf) > 0 { unsafe { memcpy(raw_data(larger), raw_data(b.buf), uint(len(b.buf))) } }
		b.buf = larger
	}
	for _ in 0..<n { append(inout b.buf, 0) }
}

concatenate :: proc(parts: []string) -> String {
	b: Builder
	for s in parts { write_string(inout b, s) }
	return finish(sink b)
}

join :: proc(parts: []string, separator: string) -> String {
	b: Builder
	for s, i in parts {
		if i > 0 { write_string(inout b, separator) }
		write_string(inout b, s)
	}
	return finish(sink b)
}

repeat :: proc(s: string, count: int) -> String {
	b: Builder
	for _ in 0..<count { write_string(inout b, s) }
	return finish(sink b)
}

// Searching. Positions count bytes; -1 means that there is none.

index_byte :: proc(s: string, x: u8) -> int {
	for i in 0..<len(s) { if s[i] == x { return i } }
	return -1
}

last_index_byte :: proc(s: string, x: u8) -> int {
	for i := len(s) - 1; i >= 0; i -= 1 { if s[i] == x { return i } }
	return -1
}

index :: proc(s, what: string) -> int {
	for i := 0; i+len(what) <= len(s); i += 1 { if s[i:i+len(what)] == what { return i } }
	return -1
}

last_index :: proc(s, what: string) -> int {
	for i := len(s) - len(what); i >= 0; i -= 1 { if s[i:i+len(what)] == what { return i } }
	return -1
}

// The first and the last of any of the bytes in `set`.
index_any :: proc(s, set: string) -> int {
	for i in 0..<len(s) { if index_byte(set, s[i]) >= 0 { return i } }
	return -1
}

last_index_any :: proc(s, set: string) -> int {
	for i := len(s) - 1; i >= 0; i -= 1 { if index_byte(set, s[i]) >= 0 { return i } }
	return -1
}

contains   :: proc(s, what: string) -> bool { return index(s, what) >= 0 }
has_prefix :: proc(s, prefix: string) -> bool { return len(s) >= len(prefix) && s[:len(prefix)] == prefix }
has_suffix :: proc(s, suffix: string) -> bool { return len(s) >= len(suffix) && s[len(s)-len(suffix):] == suffix }

// How often `what` occurs, one after the other.
count :: proc(s, what: string) -> int {
	if len(what) == 0 { return 0 }
	n := 0
	for i := 0; i+len(what) <= len(s); {
		if s[i:i+len(what)] == what { n += 1; i += len(what) } else { i += 1 }
	}
	return n
}

compare :: proc(a, b: string) -> int { return -1 if a < b else 1 if a > b else 0 }

// Without regard to the case of ASCII letters.
equal_fold :: proc(a, b: string) -> bool {
	if len(a) != len(b) { return false }
	for i in 0..<len(a) { if lower(a[i]) != lower(b[i]) { return false } }
	return true
}

// Taking apart. The pieces are parts of `s`; nothing is copied.

trim_prefix :: proc(s, prefix: string) -> string { return s[len(prefix):] if has_prefix(s, prefix) else s }
trim_suffix :: proc(s, suffix: string) -> string { return s[:len(s)-len(suffix)] if has_suffix(s, suffix) else s }

trim_space :: proc(s: string) -> string { return trim(s, " \t\r\n\v\f") }

// Cuts bytes of `set` off both ends.
trim :: proc(s, set: string) -> string { return trim_right(trim_left(s, set), set) }

trim_left :: proc(s, set: string) -> string {
	from := 0
	for from < len(s) && index_byte(set, s[from]) >= 0 { from += 1 }
	return s[from:]
}

trim_right :: proc(s, set: string) -> string {
	to := len(s)
	for to > 0 && index_byte(set, s[to-1]) >= 0 { to -= 1 }
	return s[:to]
}

// Cut at every separator. An empty separator cuts nothing.
split :: proc(s, separator: string) -> [dynamic]string {
	out: [dynamic]string
	from := 0
	for i := 0; len(separator) > 0 && i+len(separator) <= len(s); {
		if s[i:i+len(separator)] != separator { i += 1; continue }
		append(inout out, s[from:i])
		i += len(separator)
		from = i
	}
	append(inout out, s[from:])
	return out
}

split_lines :: proc(s: string) -> [dynamic]string {
	out := split(s, "\n")
	for inout line in out { line = trim_suffix(line, "\r") }
	return out
}

replace_all :: proc(s, old, new: string) -> (result: String, changed: bool) {
	if len(old) == 0 || !contains(s, old) { return String(s), false }
	b: Builder
	for i := 0; i < len(s); {
		if has_prefix(s[i:], old) {
			write_string(inout b, new)
			i += len(old)
		} else {
			write_byte(inout b, s[i])
			i += 1
		}
	}
	return finish(sink b), true
}

// ASCII letters only; everything else stays as it is.
to_lower :: proc(s: string) -> String {
	bytes := to_bytes(s)
	for inout x in bytes { x = lower(x) }
	return String(sink bytes)
}

to_upper :: proc(s: string) -> String {
	bytes := to_bytes(s)
	for inout x in bytes { if x >= 'a' && x <= 'z' { x -= 32 } }
	return String(sink bytes)
}

@(private)
lower :: proc(x: u8) -> u8 { return x+32 if x >= 'A' && x <= 'Z' else x }

// A whole number in decimal, with an optional sign.
parse_int :: proc(s: string) -> (value: int, ok: bool) {
	digits := s
	negative := has_prefix(s, "-")
	if negative || has_prefix(s, "+") { digits = s[1:] }
	if len(digits) == 0 { return 0, false }
	n := 0 // counted downwards: there is one more number below zero than above
	for i in 0..<len(digits) {
		d := digits[i]
		if d < '0' || d > '9' { return 0, false }
		x := int(d - '0')
		if n < (min(int)+x)/10 { return 0, false }
		n = n*10 - x
	}
	if negative { return n, true }
	if n == min(int) { return 0, false }
	return -n, true
}

// The rune at the start of `s` and how many bytes it takes. Bytes that are not UTF-8 are read one
// at a time, as U+FFFD.
decode_rune :: proc(s: string) -> (r: rune, size: int) {
	BAD :: rune(0xfffd)
	if len(s) == 0 { return BAD, 0 }
	first := u32(s[0])
	if first < 0x80 { return rune(first), 1 }
	n, least := 0, u32(0)
	switch {
	case first >= 0xc2 && first < 0xe0: n, least = 2, 0x80
	case first >= 0xe0 && first < 0xf0: n, least = 3, 0x800
	case first >= 0xf0 && first < 0xf5: n, least = 4, 0x10000
	case: return BAD, 1
	}
	if len(s) < n { return BAD, 1 }
	x := first & (0x7f >> uint(n))
	for i in 1..<n {
		if s[i]&0xc0 != 0x80 { return BAD, 1 }
		x = x<<6 | u32(s[i]&0x3f)
	}
	if x < least || x > 0x10ffff || x >= 0xd800 && x < 0xe000 { return BAD, 1 }
	return rune(x), n
}
