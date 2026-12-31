package sema

import "core:fmt"
import "core:strings"

// Every emitted symbol is `odin__<tree path>__<name>`. Components never contain `__`, so joining
// them with `__` is reversible and two places in the tree can never produce the same symbol.
// Composite names nest as `head__of__..__and__..__end`, with those words reserved.
path_cname :: proc(p: ^Package) -> string {
	// Nothing in a program's own tree starts like this, whatever it is called.
	if p.library { return strings.concatenate({"odin_std__", strings.trim_prefix(p.rel, "std:")}) }
	b := strings.builder_make()
	strings.write_string(&b, "odin")
	for c in p.path { fmt.sbprintf(&b, "__%s", component(c)) }
	return strings.to_string(b)
}

component :: proc(s: string) -> string {
	plain := s != "" && s[0] != '_' && s[len(s)-1] != '_' && !strings.contains(s, "__")
	switch s {
	case "of", "and", "end", "ret", "inout", "sink", "in": plain = false
	}
	for c in transmute([]byte)s {
		switch c {
		case 'a'..='z', 'A'..='Z', '0'..='9', '_':
		case: plain = false
		}
	}
	if plain && !looks_hashed(s) { return s }
	h := u64(0xcbf29ce484222325)
	b := strings.builder_make()
	for c in transmute([]byte)s {
		h = (h ~ u64(c)) * 0x100000001b3
		switch c {
		case 'a'..='z', 'A'..='Z', '0'..='9': strings.write_byte(&b, c)
		}
	}
	fmt.sbprintf(&b, "_h%016x", h)
	return strings.to_string(b)
}

// Whether a plain name could be taken for one of those made below.
@(private)
looks_hashed :: proc(s: string) -> bool {
	if len(s) < 18 || s[len(s)-18:][:2] != "_h" { return false }
	for c in transmute([]byte)s[len(s)-16:] { if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') { return false } }
	return true
}

@(private)
bracket :: proc(head: string, types: ..^Type) -> string {
	b := strings.builder_make()
	fmt.sbprintf(&b, "%s__of", head)
	for t, i in types { fmt.sbprintf(&b, "%s__%s", "__and" if i > 0 else "", t.cname) }
	strings.write_string(&b, "__end")
	return strings.to_string(b)
}
