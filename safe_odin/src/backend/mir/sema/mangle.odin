package sema

import "std:fmt"
import "std:hash"
import "std:strings"

// Every emitted symbol is `odin__<tree path>__<name>`. Components never contain `__`, so joining
// them with `__` is reversible and two places in the tree can never produce the same symbol.
// Composite names nest as `head__of__..__and__..__end`, with those words reserved,
// and what is declared in a procedure is `<procedure>__in__<name>`. One that gets too long is a
// digest in the innermost place that has all it mentions: `odin__<tree path>__long_h<digest>`.
path_cname :: proc(t: Tree, id: Package_Id) -> String {
	// Nothing in a program's own tree starts like this, whatever it is called.
	if t.packages[id].library { return fmt.aprintf("odin_std__%s", strings.trim_prefix(t.packages[id].rel, "std:")) }
	b: strings.Builder
	strings.write_string(inout b, "odin")
	for c in t.packages[id].path { fmt.sbprintf(inout b, "__%s", component(c)) }
	return strings.finish(sink b)
}

component :: proc(s: string) -> String {
	plain := s != "" && s[0] != '_' && s[len(s)-1] != '_' && !strings.contains(s, "__") && !is_reserved(s)
	for i in 0..<len(s) { if !is_letter_or_digit(s[i]) && s[i] != '_' { plain = false } }
	if plain && !looks_hashed(s) { return clone(s) }
	h := u64(0xcbf29ce484222325)
	b: strings.Builder
	for i in 0..<len(s) {
		h = (h ~ u64(s[i])) * 0x100000001b3
		if is_letter_or_digit(s[i]) { strings.write_byte(inout b, s[i]) }
	}
	fmt.sbprintf(inout b, "_h%016x", h)
	return strings.finish(sink b)
}

@(private)
is_letter_or_digit :: proc(c: u8) -> bool { return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' }

// Whether a plain name could be taken for one of those made here.
@(private)
looks_hashed :: proc(s: string) -> bool { return ends_in_hash(s, 16) || ends_in_hash(s, DIGEST) }

@(private="file")
ends_in_hash :: proc(s: string, digits: int) -> bool {
	if len(s) < digits+2 || s[len(s)-digits-2:][:2] != "_h" { return false }
	for i in len(s)-digits..<len(s) { if !(s[i] >= '0' && s[i] <= '9' || s[i] >= 'a' && s[i] <= 'f') { return false } }
	return true
}

// The symbol of a type or instance made from others; it lasts until the program ends.
@(private)
bracket :: proc(c: Checker, head: string, types: []Type_Id) -> string {
	b: strings.Builder
	fmt.sbprintf(inout b, "%s__of", head)
	for t, i in types { fmt.sbprintf(inout b, "%s__%s", "__and" if i > 0 else "", c.types.all[t].cname) }
	strings.write_string(inout b, "__end")
	return shorten(strings.finish(sink b))
}

// A type made of two of the next, and so on, would have a name that doubles every time.
@(private="file")
MAX_NAME :: 500

@(private="file")
DIGEST :: 32 // hexadecimal digits: types are the same if their symbols are, so it has to be a strong one

// A symbol that lasts until the program ends. What becomes of a long one depends on nothing but what is below the
// place that it is put in, since a compiled package can be mounted elsewhere.
@(private)
shorten :: proc(sink symbol: String) -> string {
	if len(symbol) <= MAX_NAME { return strings.leak(sink symbol) }
	parts := strings.split(string(symbol), "__")
	place: [dynamic]string
	placed := false
	for i in 0..<len(parts) {
		if !starts_name(parts[:], i) { continue }
		n := 0
		for i+n < len(parts) && !is_reserved(parts[i+n]) && !ends_in_hash(parts[i+n], DIGEST) { n += 1 }
		if i+n == len(parts) || is_reserved(parts[i+n]) { n -= 1 } // the last one is what is declared there
		if !placed { for k in 0..<n { append(inout place, parts[i+k]) } }
		placed = true
		same := 0
		for same < min(n, len(place)) && parts[i+same] == place[same] { same += 1 }
		for len(place) > same { pop(inout place) }
	}
	b: strings.Builder
	for i := 0; i < len(parts); i += 1 {
		if i > 0 { strings.write_string(inout b, "__") }
		if len(place) > 0 && starts_name(parts[:], i) {
			strings.write_string(inout b, "@")
			i += len(place) - 1
		} else { strings.write_string(inout b, parts[i]) }
	}
	relative := strings.finish(sink b)
	if len(relative) <= MAX_NAME { return strings.leak(sink symbol) }
	digest := hash.sha256(string(relative))
	at := strings.join(place[:], "__")
	return strings.leak(fmt.aprintf("%s%slong_h%s", at if len(place) > 0 else "odin", "__" if len(place) > 0 else "_", digest[:DIGEST]))
}

// Whether a symbol made here had to be shortened.
is_shortened :: proc(symbol: string) -> bool { return ends_in_hash(symbol, DIGEST) }

// Whether the name of something in the program's own tree starts at `parts[i]`.
@(private="file")
starts_name :: proc(parts: []string, i: int) -> bool { return parts[i] == "odin" && (i == 0 || parts[i-1] != "end" && is_reserved(parts[i-1])) }

@(private="file")
is_reserved :: proc(part: string) -> bool {
	switch part {
	case "of", "and", "end", "ret", "inout", "sink", "in": return true
	}
	return false
}

// A name to show, which lasts until the program ends. Of a long one, the middle is left out
// but for a few digits, by which to tell two of them apart.
@(private)
shown :: proc(sink name: String) -> string {
	if len(name) <= MAX_NAME { return strings.leak(sink name) }
	head, tail := MAX_NAME*2/3, len(name)-MAX_NAME/3
	for name[head]&0xc0 == 0x80 { head -= 1 }
	for name[tail]&0xc0 == 0x80 { tail += 1 }
	digest := hash.sha256(string(name))
	return strings.leak(strings.concatenate({name[:head], "...", digest[:8], "...", name[tail:]}))
}
