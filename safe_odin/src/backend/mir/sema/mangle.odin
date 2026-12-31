package sema

import "std:fmt"
import "std:strings"

// Every emitted symbol is `odin__<tree path>__<name>`. Components never contain `__`, so joining
// them with `__` is reversible and two places in the tree can never produce the same symbol.
// Composite names nest as `head__of__..__and__..__end`, with those words reserved.
path_cname :: proc(t: Tree, id: Package_Id) -> String {
	// Nothing in a program's own tree starts like this, whatever it is called.
	if t.packages[id].library { return fmt.aprintf("odin_std__%s", strings.trim_prefix(t.packages[id].rel, "std:")) }
	b: strings.Builder
	strings.write_string(inout b, "odin")
	for c in t.packages[id].path { fmt.sbprintf(inout b, "__%s", component(c)) }
	return strings.finish(sink b)
}

component :: proc(s: string) -> String {
	plain := s != "" && s[0] != '_' && s[len(s)-1] != '_' && !strings.contains(s, "__")
	switch s {
	case "of", "and", "end", "ret", "inout", "sink", "in": plain = false
	}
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

// Whether a plain name could be taken for one of those made above.
@(private)
looks_hashed :: proc(s: string) -> bool {
	if len(s) < 18 || s[len(s)-18:][:2] != "_h" { return false }
	for i in len(s)-16..<len(s) { if !(s[i] >= '0' && s[i] <= '9' || s[i] >= 'a' && s[i] <= 'f') { return false } }
	return true
}

// The symbol of a type or instance made from others; it lasts until the program ends.
@(private)
bracket :: proc(c: Checker, head: string, types: []Type_Id) -> string {
	b: strings.Builder
	fmt.sbprintf(inout b, "%s__of", head)
	for t, i in types { fmt.sbprintf(inout b, "%s__%s", "__and" if i > 0 else "", c.types.all[t].cname) }
	strings.write_string(inout b, "__end")
	return strings.leak(strings.finish(sink b))
}
