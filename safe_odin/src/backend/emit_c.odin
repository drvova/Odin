package backend

import "std:fmt"
import "std:math"
import "std:strings"

// The fragment being written. What is translated is passed along beside it: the checker with its
// tables, and the body with its lists.
@(private)
Emitter :: struct {
	pkg:     Package_Id,
	out:     Fragment,
	seen:    map[String]bool,  // "<what> <cname>"
	pending: [dynamic]Type_Id, // mentioned types whose definitions are still to be emitted
	maps:    [dynamic]Type_Id, // the same for the entries of maps
}

@(private)
lower_to_c :: proc(c: Checker, m: Module) -> Fragment {
	e := Emitter{pkg = m.pkg}
	for body in m.bodies { emit_proc(c, body, inout e, body.name) }
	for id in c.infos[m.pkg].order {
		entity := c.entities[id]
		if entity.kind != .Global || entity.pkg != m.pkg { continue }
		need(c, inout e, entity.type)
		add(inout e, .Global, entity.cname, fmt.aprintf("static %s %s = {{}};\n", ctype(c, entity.type), entity.cname))
	}
	if m.has_init {
		name := fmt.aprintf("%s__%s", c.infos[m.pkg].cname, m.init.name)
		emit_proc(c, m.init, inout e, name)
		add(inout e, .Init, name, "")
	}
	for inst in c.infos[m.pkg].insts { if c.insts[inst].is_foreign { emit_foreign(c, inout e, inst) } }
	start := find_main(c, m.pkg)
	if start != 0 { add(inout e, .Main, c.entities[start].cname, "") }
	for t in tests_of(c, m.pkg) { add(inout e, .Test, c.entities[t].cname, "", c.entities[t].name) }
	finish_types(c, inout e)

	for inout it in e.out.items {
		it.name = unplace_text(c.tree, m.pkg, it.name)
		it.text = unplace_text(c.tree, m.pkg, it.text)
	}
	return e.out
}

@(private)
finish_types :: proc(c: Checker, inout e: Emitter) {
	for len(e.pending) > 0 || len(e.maps) > 0 {
		if len(e.pending) > 0 {
			t := pop(inout e.pending)
			need(c, inout e, t)
			continue
		}
		m := pop(inout e.maps)
		key, elem := c.types.all[m].key, c.types.all[m].elem
		need(c, inout e, key)
		need(c, inout e, elem)
		name := entry_name(c, m)
		add(inout e, .Type, name, fmt.aprintf("typedef struct {{ uint64_t hash; %s key; %s value; }} %s;\n", ctype(c, key), ctype(c, elem), name))
	}
}

// The entries of a map are a type of their own, so a map may hold what holds the map.
@(private)
entry_name :: proc(c: Checker, m: Type_Id) -> String { return fmt.aprintf("odin_entry__of__%s__end", c.types.all[m].cname) }

@(private)
add :: proc(inout e: Emitter, s: Section, name, text: string, note := "", origin := 0) {
	if !is_first(inout e, fmt.aprintf("%d %s", int(s), name)) { return }
	append(inout e.out.items, Item{section = s, name = String(name), text = String(text), note = String(note), origin = origin})
}

// Notes that something was dealt with; false if it was already.
@(private)
is_first :: proc(inout e: Emitter, sink what: String) -> bool {
	if what in e.seen { return false }
	e.seen[what] = true
	return true
}

@(private)
is_added :: proc(e: Emitter, s: Section, name: string) -> bool { return fmt.aprintf("%d %s", int(s), name) in e.seen }

// Types.

@(private)
ctype :: proc(c: Checker, id: Type_Id) -> String {
	t := c.types.all[id]
	#partial switch t.kind {
	case .Void:       return "void"
	case .Bool:       return "bool"
	case .Int, .Enum: return fmt.aprintf("%sint%d_t", "" if t.signed else "u", t.bits)
	case .Rune:       return "int32_t"
	case .Float:      return String("float" if t.bits == 32 else "double")
	case .String:     return "odin_string"
	case .Cstring:    return "const char *"
	case .Rawptr:     return "void *"
	case .Thread:     return "odin_thread"
	case .Pointer, .Multi_Pointer, .Ref: return fmt.aprintf("%s *", ctype(c, t.elem))
	}
	return String(t.cname)
}

@(private)
is_aggregate :: proc(c: Checker, t: Type_Id) -> bool {
	#partial switch kind_of(c, t) {
	case .Array, .Slice, .Dynamic, .Map, .Struct, .Tuple, .Union, .String: return true
	}
	return false
}

// Makes a name usable behind a pointer, and its definition available by the end of the fragment.
@(private)
mention :: proc(c: Checker, inout e: Emitter, id: Type_Id) {
	t := c.types.all[id]
	#partial switch t.kind {
	case .Pointer, .Multi_Pointer, .Ref: mention(c, inout e, t.elem); return
	case .Proc: need(c, inout e, id); return
	case .Array, .Slice, .Dynamic, .Map, .Struct, .Tuple, .Union:
		if t.text { return } // the runtime defines it
	case: return
	}
	if !is_added(e, .Fwd, t.cname) {
		add(inout e, .Fwd, t.cname, fmt.aprintf("typedef struct %s %s;\n", t.cname, t.cname))
		append(inout e.pending, id)
	}
}

// Makes a type complete: everything it contains by value is defined before it.
@(private)
need :: proc(c: Checker, inout e: Emitter, id: Type_Id) {
	t := c.types.all[id]
	b: strings.Builder
	#partial switch t.kind {
	case .Pointer, .Multi_Pointer, .Ref: mention(c, inout e, id); return
	case .Proc:
		if !is_first(inout e, fmt.aprintf("proc %s", t.cname)) { return }
		mention(c, inout e, t.result)
		for i in 0..<int(t.params.count) { mention(c, inout e, param_of(c.types, id, i).type) }
		add(inout e, .Fwd, t.cname, fmt.aprintf("typedef void (*%s)(void);\n", t.cname) if is_opaque(c, id) else fmt.aprintf("typedef %s;\n", pointer_to_proc(c, id, t.cname)))
		return
	case .Array, .Slice, .Dynamic, .Map, .Struct, .Tuple, .Union:
		if t.text { return } // the runtime defines it
	case: return
	}
	if !is_first(inout e, fmt.aprintf("need %s", t.cname)) { return }
	add(inout e, .Fwd, t.cname, fmt.aprintf("typedef struct %s %s;\n", t.cname, t.cname))
	fmt.sbprintf(inout b, "struct %s {{", t.cname)
	#partial switch t.kind {
	case .Slice, .Dynamic:
		mention(c, inout e, t.elem)
		fmt.sbprintf(inout b, " %s *data; int64_t len%s; ", ctype(c, t.elem), ", cap" if t.kind == .Dynamic else "")
	case .Map:
		mention(c, inout e, t.key)
		mention(c, inout e, t.elem)
		append(inout e.maps, id)
		strings.write_string(inout b, " odin_map m; ")
	case .Array:
		need(c, inout e, t.elem)
		fmt.sbprintf(inout b, " %s v[%d]; ", ctype(c, t.elem), max(t.count, 1))
	case .Struct, .Tuple:
		for i in 0..<int(t.fields.count) {
			f := field_of(c.types, id, i)
			need(c, inout e, f.type)
			fmt.sbprintf(inout b, " %s %s;", ctype(c, f.type), field_name(c, id, i))
		}
		strings.write_string(inout b, " " if t.fields.count > 0 else " uint8_t empty; ")
	case .Union:
		strings.write_string(inout b, " int64_t tag; union {")
		for i in 0..<int(t.variants.count) {
			v := variant_of(c.types, id, i)
			need(c, inout e, v)
			fmt.sbprintf(inout b, " %s v%d;", ctype(c, v), i)
		}
		strings.write_string(inout b, " } u; ")
	}
	strings.write_string(inout b, "};\n")
	add(inout e, .Type, t.cname, strings.finish(sink b))
}

@(private)
field_name :: proc(c: Checker, t: Type_Id, i: int) -> String {
	return fmt.aprintf("f%d", i) if kind_of(c, t) == .Tuple else fmt.aprintf("f_%s", component(field_of(c.types, t, i).name))
}

// `inout` and larger `in` parameters are borrowed, so they arrive as pointers.
@(private)
param_ctype :: proc(c: Checker, p: Param) -> String {
	if p.mode == .Inout || p.mode != .Sink && !is_scalar(c, p.type) { return fmt.aprintf("%s *", ctype(c, p.type)) }
	return ctype(c, p.type)
}

// Foreign procedures. Each is reached through a thunk in a file of its own, where C's names cannot
// collide with the runtime's. The thunk of a vendored procedure sees the C source itself, so the C
// compiler checks the call against the real declaration.

@(private)
foreign_ctype :: proc(c: Checker, t: Type_Id) -> String {
	#partial switch kind_of(c, t) {
	case .Pointer, .Multi_Pointer, .Rawptr: return "void *"
	case .Proc: return "odin_fn"
	}
	return ctype(c, t)
}

@(private)
emit_foreign :: proc(c: Checker, inout e: Emitter, id: Inst_Id) {
	c_name :: proc(c: Checker, pkg: Package_Id, id: Type_Id) -> string {
		t := c.types.all[id]
		return c.entities[t.entity].link_name if c.entities[t.entity].link_name != "" else c_type_of(c.tree, pkg, t.name)
	}
	same_layout :: proc(c: Checker, inout b: strings.Builder, t: Type_Id, foreign_name: string) {
		fmt.sbprintf(inout b, "\tstatic_assert(sizeof(%s) == sizeof(%s) && alignof(%s) == alignof(%s), \"the layout of `%s` differs from its C declaration\");\n",
			foreign_name, ctype(c, t), foreign_name, ctype(c, t), type_name(c, t))
	}
	cname, link_name, type := c.insts[id].cname, c.insts[id].link_name, c.insts[id].type
	origin := 0 if !c.insts[id].vendored else c.insts[id].c_source+1 if c.insts[id].c_source >= 0 else -1
	count := int(c.types.all[type].params.count)
	params, passed, copies, b: strings.Builder
	types := Emitter{pkg = e.pkg}
	for i in 0..<count {
		p := param_of(c.types, type, i)
		fmt.sbprintf(inout params, "%s%s odin_p%d", ", " if i > 0 else "", foreign_ctype(c, p.type), i)
		if i > 0 { strings.write_string(inout passed, ", ") }
		if kind_of(c, p.type) == .Struct {
			need(c, inout types, p.type)
			name := c_name(c, e.pkg, p.type)
			same_layout(c, inout copies, p.type, name)
			fmt.sbprintf(inout copies, "\t%s odin_a%d; memcpy(&odin_a%d, &odin_p%d, sizeof odin_a%d);\n", name, i, i, i, i)
			fmt.sbprintf(inout passed, "odin_a%d", i)
		} else { fmt.sbprintf(inout passed, "%sodin_p%d", "(void *)" if origin > 0 && (is_raw(c, p.type) || kind_of(c, p.type) == .Proc) else "", i) }
	}
	if count == 0 { strings.write_string(inout params, "void") }
	r := c.types.all[type].result
	result, args := foreign_ctype(c, r), strings.finish(sink params)
	add(inout e, .Proto, cname, fmt.aprintf("%s %s(%s);\n", result, cname, args))
	if origin <= 0 { fmt.sbprintf(inout b, "extern %s %s(%s);\n", result, link_name, args) }
	fmt.sbprintf(inout b, "%s %s(%s) {{\n%s", result, cname, args, strings.finish(sink copies))
	call := fmt.aprintf("%s(%s)", link_name, strings.finish(sink passed))
	switch {
	case kind_of(c, r) == .Void: fmt.sbprintf(inout b, "\t%s;\n", call)
	case kind_of(c, r) == .Struct:
		need(c, inout types, r)
		name := c_name(c, e.pkg, r)
		same_layout(c, inout b, r, name)
		fmt.sbprintf(inout b, "\t%s odin_c = %s;\n\t%s odin_r; memcpy(&odin_r, &odin_c, sizeof odin_r);\n\treturn odin_r;\n", name, call, ctype(c, r))
	case kind_of(c, r) == .Proc:     fmt.sbprintf(inout b, "\treturn (odin_fn)%s;\n", call)
	case is_raw(c, r) && origin > 0: fmt.sbprintf(inout b, "\treturn (void *)%s;\n", call)
	case: fmt.sbprintf(inout b, "\treturn %s;\n", call)
	}
	strings.write_string(inout b, "}\n")

	// Both files spell out the structs that travel between them.
	for i in 0..<count { need(c, inout e, param_of(c.types, type, i).type) }
	need(c, inout e, r)
	finish_types(c, inout types)
	for section in ([]Section{.Fwd, .Type}) {
		for it in types.out.items { if it.section == section { add(inout e, .Foreign, fmt.aprintf("%d %v %s", origin, section, it.name), it.text, origin = origin) } }
	}
	add(inout e, .Foreign, cname, strings.finish(sink b), link_name, origin)
}

// Procedures.

// Some C compilers write a type out in full, which takes forever if it has two of the next, and so on. So a long one
// is known as a pointer to some procedure only, and gets its real type where it is called.
@(private)
is_opaque :: proc(c: Checker, t: Type_Id) -> bool { return kind_of(c, t) == .Proc && is_shortened(c.types.all[t].cname) }

// Declares `name` as a pointer to a procedure of type `id`.
@(private)
pointer_to_proc :: proc(c: Checker, id: Type_Id, name: string) -> String {
	t := c.types.all[id]
	b: strings.Builder
	fmt.sbprintf(inout b, "%s (*%s)(", ctype(c, t.result), name)
	for i in 0..<int(t.params.count) { fmt.sbprintf(inout b, "%s%s", ", " if i > 0 else "", param_ctype(c, param_of(c.types, id, i))) }
	strings.write_string(inout b, "void)" if t.params.count == 0 else ")")
	return strings.finish(sink b)
}

@(private)
callable :: proc(c: Checker, t: Type_Id, value: string) -> String {
	return fmt.aprintf("((%s)%s)", pointer_to_proc(c, t, ""), value) if is_opaque(c, t) else String(value)
}

@(private)
signature :: proc(c: Checker, body: Body, name: string) -> String {
	b: strings.Builder
	fmt.sbprintf(inout b, "static %s %s(", ctype(c, body.locals[RETURN].type), name)
	for i in 1..=body.params { fmt.sbprintf(inout b, "%s%s _%d", ", " if i > 1 else "", ctype(c, body.locals[i].type), i) }
	strings.write_string(inout b, "void)" if body.params == 0 else ")")
	return strings.finish(sink b)
}

@(private)
emit_proc :: proc(c: Checker, body: Body, inout e: Emitter, name: string) {
	b: strings.Builder
	head := signature(c, body, name)
	for l in body.locals { need(c, inout e, l.type) }
	add(inout e, .Proto, name, fmt.aprintf("%s;\n", head))
	if body.inst != 0 { fmt.sbprintf(inout b, "// %s\n", c.insts[body.inst].name) }
	fmt.sbprintf(inout b, "%s {{\n", head)
	for l, i in body.locals {
		if i >= 1 && i <= body.params || kind_of(c, l.type) == .Void { continue }
		fmt.sbprintf(inout b, "\t%s _%d = {{}};", ctype(c, l.type), i)
		if l.name != "" && i > 0 { fmt.sbprintf(inout b, " // %s", l.name) }
		strings.write_string(inout b, "\n")
	}
	reachable := reachable_blocks(body)
	tails := find_tails(c, body, inout e, reachable[:])
	for block, i in body.blocks {
		if !reachable[i] { continue }
		fmt.sbprintf(inout b, "bb%d:;\n", i)
		for s in block.stmts[:tails.blocks[i].from] { emit_stmt(c, body, inout e, inout b, s) }
		emit_tail(c, body, inout e, inout b, tails, i)
	}
	strings.write_string(inout b, "}\n")
	add(inout e, .Func, name, strings.finish(sink b))
}

@(private)
emit_terminator :: proc(c: Checker, body: Body, inout e: Emitter, inout b: strings.Builder, t: Terminator) {
	switch t.kind {
	case .Goto:   fmt.sbprintf(inout b, "\tgoto bb%d;\n", int(target_at(body, t, 0)))
	case .Branch: fmt.sbprintf(inout b, "\tif (%s) goto bb%d; else goto bb%d;\n", operand(c, body, inout e, t.cond), int(target_at(body, t, 0)), int(target_at(body, t, 1)))
	case .Switch:
		fmt.sbprintf(inout b, "\tswitch (%s) {{\n", operand(c, body, inout e, t.cond))
		for i in 0..<int(t.values.count) { fmt.sbprintf(inout b, "\tcase %s: goto bb%d;\n", w_text(body.values[int(t.values.first)+i]), int(target_at(body, t, i))) }
		fmt.sbprintf(inout b, "\tdefault: goto bb%d;\n\t}}\n", int(target_at(body, t, int(t.targets.count)-1)))
	case .Return: fmt.sbprintf(inout b, "\treturn%s;\n", " _0" if kind_of(c, body.locals[RETURN].type) != .Void else "")
	case .Unreachable, .Missing_Return, .None: strings.write_string(inout b, "\tabort();\n")
	}
}

@(private)
location :: proc(c: Checker, body: Body, e: Emitter, s: Span) -> String {
	pkg := c.insts[body.inst].pkg if body.inst != 0 else e.pkg
	rel, name := c.tree.packages[pkg].rel, s.file[strings.last_index_any(s.file, "/\\")+1:]
	line := locate(c.sink, s.file, s.start).line
	if c.tree.packages[pkg].library { return fmt.aprintf("\"%s\", %d", quoted(strings.concatenate({rel, "/", name})), line) }
	full := strings.concatenate({rel, "/" if rel != "" else "", name})
	return fmt.aprintf("\"%s%s\", %d", DIR, quoted(strings.trim_prefix(full, home_prefix(c.tree, e.pkg))), line)
}

// The inside of a C string literal. Placeholders cannot appear in it: `_` and control bytes are escaped.
@(private)
quoted :: proc(s: string) -> String {
	b: strings.Builder
	for i in 0..<len(s) {
		x := s[i]
		switch x {
		case '"', '\\', '?', '_', 0..=31, 127..=255: fmt.sbprintf(inout b, "\\%03o", x)
		case: strings.write_byte(inout b, x)
		}
	}
	return strings.finish(sink b)
}

@(private)
place :: proc(c: Checker, body: Body, p: Place) -> String {
	s := fmt.aprintf("_%d", int(p.local)) if p.local != GLOBAL else String(c.entities[p.global].cname)
	t := body.locals[p.local].type if p.local != GLOBAL else c.entities[p.global].type
	for i in 0..<int(p.proj.count) {
		proj := proj_at(body, p, i)
		switch proj.kind {
		case .Deref:   s = fmt.aprintf("(*%s)", s)
		case .Field:   s = fmt.aprintf("%s.%s", s, field_name(c, t, proj.index))
		case .Payload: s = fmt.aprintf("%s.u.v%d", s, proj.index)
		case .Key, .Value:
			s = fmt.aprintf("((%s *)%s.m.data)[_%d].%s", entry_name(c, t), s, int(proj.local), "key" if proj.kind == .Key else "value")
		case .Index:
			#partial switch kind_of(c, t) {
			case .Array:         s = fmt.aprintf("%s.v[_%d]", s, int(proj.local))
			case .Multi_Pointer: s = fmt.aprintf("%s[_%d]", s, int(proj.local))
			case: s = fmt.aprintf("%s.data[_%d]", s, int(proj.local))
			}
		}
		t = project_type(c, t, proj)
	}
	return s
}

@(private)
integer :: proc(v: Wide) -> String {
	if w_cmp(v, wide(min(int))) == 0 { return "(-9223372036854775807ll - 1)" }
	return fmt.aprintf("%s%s", w_text(v), "ull" if w_cmp(v, wide(max(int))) > 0 else "ll")
}

@(private)
operand :: proc(c: Checker, body: Body, inout e: Emitter, o: Operand) -> String {
	switch o.kind {
	case .Copy, .Move: return place(c, body, o.place)
	case .Proc:
		if c.insts[o.inst].is_foreign || is_opaque(c, o.type) { return fmt.aprintf("(%s)%s", ctype(c, o.type), c.insts[o.inst].cname) }
		return String(c.insts[o.inst].cname)
	case .Const:
		v := c.exprs[o.value]
		#partial switch v.kind {
		case .Const_Int:  return fmt.aprintf("(%s)%s", ctype(c, o.type), integer(v.int_val))
		case .Const_Bool: return String("true" if v.flag else "false")
		case .Const_Float:
			if v.flt_val != v.flt_val { return not_a_number(v.flt_val, ctype(c, o.type) == "float") }
			if v.flt_val-v.flt_val != 0 { return fmt.aprintf("(%s)(%s1e999)", ctype(c, o.type), "-" if v.flt_val < 0 else "") }
			return fmt.aprintf("(%s)%s", ctype(c, o.type), scientific(v.flt_val))
		case .Const_String:
			if kind_of(c, o.type) == .Cstring { return fmt.aprintf("\"%s\"", quoted(v.str_val)) }
			return fmt.aprintf("(odin_string){{(const uint8_t *)\"%s\", %d}}", quoted(v.str_val), len(v.str_val))
		}
		// zero
		need(c, inout e, o.type)
		if is_aggregate(c, o.type) { return fmt.aprintf("(%s){{}}", ctype(c, o.type)) }
		#partial switch kind_of(c, o.type) {
		case .Pointer, .Multi_Pointer, .Rawptr, .Cstring, .Proc, .Thread: return "nullptr"
		case .Bool: return "false"
		}
		return fmt.aprintf("(%s)0", ctype(c, o.type))
	}
	return ""
}

// A finite number with 17 digits after the point, what C calls `%.17e`. There is no verb for it, so
// all of its digits are worked out, and then rounded once: half of the last place goes to the even digit.
@(private)
scientific :: proc(v: f64) -> String {
	LIMB   :: 1_000_000_000
	DIGITS :: 18
	m, two, ten := abs(v), 0, 0
	n := u64(0)
	if m != 0 {
		for m < 4503599627370496 { m *= 2; two -= 1 }
		for m >= 9007199254740992 { m /= 2; two += 1 }
		limbs: [dynamic]u64 // the lowest first
		for rest := u64(m); rest > 0; rest /= LIMB { append(inout limbs, rest%LIMB) }
		for two != 0 {
			// A half is five tenths.
			by := u64(2)
			if two > 0 { two -= 1 } else { by = 5; two += 1; ten -= 1 }
			carry := u64(0)
			for i in 0..<len(limbs) {
				x := limbs[i]*by + carry
				limbs[i] = x % LIMB
				carry = x / LIMB
			}
			if carry > 0 { append(inout limbs, carry) }
		}
		digits: strings.Builder
		fmt.sbprintf(inout digits, "%d", limbs[len(limbs)-1])
		for i := len(limbs) - 2; i >= 0; i -= 1 { fmt.sbprintf(inout digits, "%09d", limbs[i]) }
		text := strings.finish(sink digits)
		ten += len(text) - 1
		for i in 0..<DIGITS { n = n*10 + (u64(text[i]-'0') if i < len(text) else 0) }
		if len(text) > DIGITS {
			more := text[DIGITS] > '5' || text[DIGITS] == '5' && n%2 == 1
			if text[DIGITS] == '5' { for i in DIGITS+1..<len(text) { if text[i] != '0' { more = true } } }
			if more { n += 1 }
			if n == 1_000_000_000_000_000_000 { n /= 10; ten += 1 }
		}
	}
	// Only its text tells -0.0 from 0.0.
	negative := strings.has_prefix(fmt.aprintf("%.1f", v), "-")
	return fmt.aprintf("%s%d.%017de%s%02d", "-" if negative else "", n/100_000_000_000_000_000, n%100_000_000_000_000_000, "-" if ten < 0 else "+", abs(ten))
}

// Raw pointers may be nil; everything else that is dereferenced is a live borrow.
@(private)
check_pointers :: proc(c: Checker, body: Body, e: Emitter, inout b: strings.Builder, p: Place, span: Span) {
	t := body.locals[p.local].type if p.local != GLOBAL else c.entities[p.global].type
	for i in 0..<int(p.proj.count) {
		proj := proj_at(body, p, i)
		if proj.kind == .Deref && kind_of(c, t) == .Pointer || proj.kind == .Index && kind_of(c, t) == .Multi_Pointer {
			pointer := p
			pointer.proj.count = u32(i)
			fmt.sbprintf(inout b, "\todin_nil_check(%s != nullptr, %s);\n", place(c, body, pointer), location(c, body, e, span))
		}
		t = project_type(c, t, proj)
	}
}

@(private)
emit_drop :: proc(c: Checker, body: Body, inout e: Emitter, inout b: strings.Builder, l: Local_Id) {
	fmt.sbprintf(inout b, "\t%s(&_%d);\n", drop_proc(c, inout e, body.locals[l].type), int(l))
}

@(private)
emit_stmt :: proc(c: Checker, body: Body, inout e: Emitter, inout b: strings.Builder, s: Stmt) {
	acc: [dynamic]Access
	accesses_of(body, s, inout acc)
	for a in acc { if a.kind != .Dead { check_pointers(c, body, e, inout b, a.place, s.span) } }
	switch s.kind {
	case .Assign: emit_assign(c, body, inout e, inout b, s)
	case .Dead:
	case .Leave: for i in 0..<int(s.args.count) { if x := cleanup_at(body, s.args, i); x.drop { emit_drop(c, body, inout e, inout b, x.local) } }
	case .Drop:
		t := place_type(c, body, s.place)
		fmt.sbprintf(inout b, "\t%s(&%s);\n", drop_proc(c, inout e, t), place(c, body, s.place))
	case .Bounds_Check:
		t := c.types.all[place_type(c, body, s.place)]
		n := fmt.aprintf("%d", t.count) if t.kind == .Array else fmt.aprintf("%s.len", place(c, body, s.place))
		index := operand_at(body, s.args, 0)
		if c.types.all[index.type].signed { fmt.sbprintf(inout b, "\todin_bounds_check((int64_t)%s, %s, %s);\n", operand(c, body, inout e, index), n, location(c, body, e, s.span)) } else {
			fmt.sbprintf(inout b, "\todin_bounds_check_unsigned((uint64_t)%s, %s, %s);\n", operand(c, body, inout e, index), n, location(c, body, e, s.span))
		}
	case .Call:
		strings.write_string(inout b, "\t")
		if s.has_place { fmt.sbprintf(inout b, "%s = ", place(c, body, s.place)) }
		foreign_call := s.callee.kind == .Proc && c.insts[s.callee.inst].is_foreign
		if s.callee.kind == .Proc { fmt.sbprintf(inout b, "%s(", c.insts[s.callee.inst].cname) } else {
			callee := operand(c, body, inout e, s.callee)
			fmt.sbprintf(inout b, "(odin_nil_check(%s != nullptr, %s), %s)(", callee, location(c, body, e, s.span), callable(c, s.callee.type, callee))
		}
		for i in 0..<int(s.args.count) {
			o := operand_at(body, s.args, i)
			if i > 0 { strings.write_string(inout b, ", ") }
			if foreign_call && kind_of(c, o.type) == .Proc { strings.write_string(inout b, "(odin_fn)") }
			strings.write_string(inout b, operand(c, body, inout e, o))
		}
		strings.write_string(inout b, ");\n")
	case .Builtin: emit_builtin(c, body, inout e, inout b, s)
	}
}

@(private)
emit_assign :: proc(c: Checker, body: Body, inout e: Emitter, inout b: strings.Builder, s: Stmt) {
	v := s.value
	if kind_of(c, v.type) == .Void { return }
	d := place(c, body, s.place)
	switch v.kind {
	case .Use:           fmt.sbprintf(inout b, "\t%s = %s;\n", d, operand(c, body, inout e, v.a))
	case .Unary:         fmt.sbprintf(inout b, "\t%s = %s;\n", d, unary(c, body, inout e, v))
	case .Binary:        fmt.sbprintf(inout b, "\t%s = %s;\n", d, binary(c, body, inout e, v, s.span))
	case .Cast:          fmt.sbprintf(inout b, "\t%s = %s;\n", d, cast_text(c, body, inout e, v))
	case .Ref, .Address: fmt.sbprintf(inout b, "\t%s = &%s;\n", d, place(c, body, v.place))
	case .Len, .Cap:
		is_map := kind_of(c, place_type(c, body, v.place)) == .Map
		fmt.sbprintf(inout b, "\t%s = %s%s.%s;\n", d, place(c, body, v.place), ".m" if is_map else "", "len" if v.kind == .Len else "cap")
	case .Next:
		m := place(c, body, v.place)
		fmt.sbprintf(inout b, "\t%s = odin_map_next(&%s.m, %s, sizeof(%s));\n", d, m, operand(c, body, inout e, v.a), entry_name(c, place_type(c, body, v.place)))
	case .Lookup:
		m, t := place(c, body, v.place), place_type(c, body, v.place)
		if v.missing == .Insert {
			fmt.sbprintf(inout b, "\t%s = %s(&%s, %s, %s);\n", d, map_put(c, inout e, t), m, operand(c, body, inout e, v.a), location(c, body, e, s.span))
			return
		}
		fmt.sbprintf(inout b, "\t{{ int64_t at = %s(&%s, %s);", map_find(c, inout e, t), m, probe(c, body, inout e, t, v.a))
		if v.missing == .Panic {
			fmt.sbprintf(inout b, " if (at < 0) odin_panic(\"key not found in the map\", %s); %s = &((%s *)%s.m.data)[at].value; }}\n", location(c, body, e, s.span), d, entry_name(c, t), m)
		} else {
			elem := c.types.all[t].elem
			missing := fmt.aprintf("odin_zero__of__%s__end", c.types.all[elem].cname)
			// Not `const`, so that it takes no room in the program's file. It is only lent to be read.
			add(inout e, .Proto, missing, fmt.aprintf("static %s %s;\n", ctype(c, elem), missing))
			fmt.sbprintf(inout b, " %s = at >= 0 ? &((%s *)%s.m.data)[at].value : (%s *)&%s; }}\n", d, entry_name(c, t), m, ctype(c, elem), missing)
		}
	case .Tag: fmt.sbprintf(inout b, "\t%s = %s.tag;\n", d, place(c, body, v.place))
	case .Transmute:
		fmt.sbprintf(inout b, "\t{{ %s from = %s; static_assert(sizeof from == sizeof %s); memcpy(&%s, &from, sizeof from); }}\n", ctype(c, v.a.type), operand(c, body, inout e, v.a), d, d)
	case .Wrap:
		// The payload is copied in as bytes; the rest of the union stays zero.
		tag := v.index if c.types.all[v.type].no_nil else v.index+1
		fmt.sbprintf(inout b, "\t{{ %s from = %s; %s to = {{}}; to.tag = %d; memcpy(&to.u, &from, sizeof from); %s = to; }}\n", ctype(c, v.a.type), operand(c, body, inout e, v.a), ctype(c, v.type), tag, d)
	case .Aggregate:
		fmt.sbprintf(inout b, "\t%s = (%s){{", d, ctype(c, v.type))
		nested := kind_of(c, v.type) == .Array && v.ops.count > 0
		if nested { strings.write_string(inout b, "{") }
		for i in 0..<int(v.ops.count) { fmt.sbprintf(inout b, "%s%s", ", " if i > 0 else "", operand(c, body, inout e, operand_at(body, v.ops, i))) }
		if nested { strings.write_string(inout b, "}") }
		strings.write_string(inout b, "};\n")
	case .Slice:
		t := c.types.all[place_type(c, body, v.place)]
		base := place(c, body, v.place)
		data, n := fmt.aprintf("%s.data", base), fmt.aprintf("%s.len", base)
		#partial switch t.kind {
		case .Array:         data, n = fmt.aprintf("%s.v", base), fmt.aprintf("%d", t.count)
		case .Multi_Pointer: data, n = clone(base), String("INT64_MAX")
		}
		bound :: proc(c: Checker, body: Body, inout e: Emitter, o: Operand, span: Span) -> String {
			if c.types.all[o.type].signed || c.types.all[o.type].bits < 64 { return fmt.aprintf("(int64_t)%s", operand(c, body, inout e, o)) }
			return fmt.aprintf("odin_slice_bound(%s, %s)", operand(c, body, inout e, o), location(c, body, e, span))
		}
		lo := bound(c, body, inout e, v.a, s.span) if v.has_a else String("0")
		hi := bound(c, body, inout e, v.b, s.span) if v.has_b else clone(n)
		element := String("const uint8_t") if t.kind == .String else ctype(c, t.elem)
		// Adding even zero to a null pointer is undefined, and an empty array has one.
		fmt.sbprintf(inout b, "\t{{ int64_t lo = %s, hi = %s; %s *data = %s; odin_slice_check(lo, hi, %s, %s); %s = (%s){{data != nullptr ? data + lo : data, hi - lo}}; }}\n",
			lo, hi, element, data, n, location(c, body, e, s.span), d, ctype(c, v.type))
	}
}

@(private)
unary :: proc(c: Checker, body: Body, inout e: Emitter, v: Rvalue) -> String {
	a := operand(c, body, inout e, v.a)
	t := ctype(c, v.type)
	#partial switch v.op {
	case .Not: return fmt.aprintf("!%s", a)
	case .Xor: return fmt.aprintf("(%s)~(uint64_t)%s", t, a)
	}
	if kind_of(c, v.type) == .Float { return fmt.aprintf("-%s", a) }
	return fmt.aprintf("(%s)(0 - (uint64_t)%s)", t, a)
}

@(private)
binary :: proc(c: Checker, body: Body, inout e: Emitter, v: Rvalue, span: Span) -> String {
	x, y := operand(c, body, inout e, v.a), operand(c, body, inout e, v.b)
	t := c.types.all[v.a.type]
	result := ctype(c, v.type)
	#partial switch v.op {
	case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq:
		op := op_text(v.op)
		if t.kind == .String { return fmt.aprintf("odin_compare(%s, %s) %s 0", x, y, op) }
		return fmt.aprintf("%s %s %s", x, op, y)
	}
	if t.kind == .Float { return fmt.aprintf("(%s)(%s %s %s)", result, x, op_text(v.op), y) }
	// Unsigned arithmetic wraps where signed arithmetic would be undefined.
	#partial switch v.op {
	case .Add, .Sub, .Mul, .And, .Or: return fmt.aprintf("(%s)((uint64_t)%s %s (uint64_t)%s)", result, x, op_text(v.op), y)
	case .Xor:     return fmt.aprintf("(%s)((uint64_t)%s ^ (uint64_t)%s)", result, x, y)
	case .And_Not: return fmt.aprintf("(%s)((uint64_t)%s & ~(uint64_t)%s)", result, x, y)
	}
	at := location(c, body, e, span)
	#partial switch v.op {
	case .Quo, .Mod, .Mod_Mod:
		if !t.signed { return fmt.aprintf("(%s)%s(%s, %s, %s)", result, "odin_udiv" if v.op == .Quo else "odin_umod", x, y, at) }
		lo, _ := int_range(c, v.a.type)
		return fmt.aprintf("(%s)%s(%s, %s, %s, %s)", result, "odin_div" if v.op == .Quo else "odin_mod" if v.op == .Mod else "odin_mod_mod", x, y, integer(lo), at)
	case .Shl, .Shr:
		n := fmt.aprintf("odin_shift_count(%s, %s)", y, at) if c.types.all[v.b.type].signed else clone(y)
		f := "odin_shl" if v.op == .Shl else "odin_sar" if t.signed else "odin_shr"
		return fmt.aprintf("(%s)%s(%s%s, %s, %d)", result, f, "(uint64_t)" if v.op == .Shl else "", x, n, t.bits)
	}
	return ""
}

@(private)
cast_text :: proc(c: Checker, body: Body, inout e: Emitter, v: Rvalue) -> String {
	a := operand(c, body, inout e, v.a)
	from, to := kind_of(c, v.a.type), kind_of(c, v.type)
	result := ctype(c, v.type)
	if to == .String && from == .Slice { return fmt.aprintf("(odin_string){{%s.data, %s.len}}", a, a) }
	if from == .Float && to != .Float {
		lo, hi := int_range(c, v.type)
		if to == .Rune { lo, hi = wide(int(min(i32))), wide(int(max(i32))) }
		above := w_f64(w_add(hi, wide(1)))
		if to == .Rune || c.types.all[v.type].signed {
			return fmt.aprintf("(%s)odin_float_to_int(%s, %.1f, %.1f, %s, %s)", result, a, w_f64(lo), above, integer(lo), integer(hi))
		}
		return fmt.aprintf("(%s)odin_float_to_uint(%s, %.1f, %s)", result, a, above, integer(hi))
	}
	if to == .Int && is_pointer(c, v.a.type) { return fmt.aprintf("(%s)(uintptr_t)%s", result, a) }
	if is_pointer(c, v.type) && from == .Int { return fmt.aprintf("(%s)(uintptr_t)%s", result, a) }
	return fmt.aprintf("(%s)%s", result, a)
}

@(private)
is_pointer :: proc(c: Checker, t: Type_Id) -> bool {
	#partial switch kind_of(c, t) {
	case .Pointer, .Multi_Pointer, .Rawptr, .Cstring: return true
	}
	return false
}

@(private)
emit_builtin :: proc(c: Checker, body: Body, inout e: Emitter, inout b: strings.Builder, s: Stmt) {
	at := location(c, body, e, s.span)
	d := place(c, body, s.place) if s.has_place else String{}
	count := int(s.args.count)
	arg: Operand // the first one, and what it is or points to
	if count > 0 { arg = operand_at(body, s.args, 0) }
	target := c.types.all[arg.type].elem
	// What the result is of.
	made := place_type(c, body, s.place) if s.has_place else Type_Id(0)
	#partial switch s.builtin {
	case .Append:
		r := operand(c, body, inout e, arg)
		fmt.sbprintf(inout b, "\t%s->data = odin_grow(%s->data, %s->len, &%s->cap, %d, sizeof(%s), %s);\n", r, r, r, r, count-1, ctype(c, c.types.all[target].elem), at)
		for i in 1..<count { fmt.sbprintf(inout b, "\t%s->data[%s->len++] = %s;\n", r, r, operand(c, body, inout e, operand_at(body, s.args, i))) }
	case .Pop:
		r := operand(c, body, inout e, arg)
		fmt.sbprintf(inout b, "\tif (%s->len == 0) odin_panic(\"pop from an empty array\", %s);\n\t%s = %s->data[--%s->len];\n", r, at, d, r, r)
	case .Contains:
		fmt.sbprintf(inout b, "\t%s = %s(%s, %s) >= 0;\n", d, map_find(c, inout e, target), operand(c, body, inout e, arg), probe(c, body, inout e, target, operand_at(body, s.args, 1)))
	case .Map_Set:
		elem := c.types.all[target].elem
		v := ctype(c, elem)
		fmt.sbprintf(inout b, "\t{{ %s value = %s; %s *to = %s(%s, %s, %s);", v, operand(c, body, inout e, operand_at(body, s.args, 2)), v,
			map_put(c, inout e, target), operand(c, body, inout e, arg), operand(c, body, inout e, operand_at(body, s.args, 1)), at)
		if needs_drop(c, elem) { fmt.sbprintf(inout b, " %s(to);", drop_proc(c, inout e, elem)) }
		strings.write_string(inout b, " *to = value; }\n")
	case .Delete_Key:
		m, entry := operand(c, body, inout e, arg), entry_name(c, target)
		result := ctype(c, made)
		fmt.sbprintf(inout b, "\t{{ int64_t at = %s(%s, %s); %s = (%s){{}}; if (at >= 0) {{ %s *entry = &((%s *)%s->m.data)[at]; %s = (%s){{entry->key, entry->value}}; *entry = (%s){{}}; odin_map_removed(&%s->m); }} }}\n",
			map_find(c, inout e, target), m, probe(c, body, inout e, target, operand_at(body, s.args, 1)), d, result, entry, entry, m, d, result, entry, m)
	case .Clear:
		r := operand(c, body, inout e, arg)
		elem := c.types.all[target].elem
		if kind_of(c, target) == .Map {
			if needs_drop(c, c.types.all[target].key) || needs_drop(c, elem) { fmt.sbprintf(inout b, "\t%s(%s);\n", drop_entries(c, inout e, target), r) }
			fmt.sbprintf(inout b, "\todin_map_clear(&%s->m, sizeof(%s));\n", r, entry_name(c, target))
			return
		}
		if needs_drop(c, elem) { fmt.sbprintf(inout b, "\tfor (int64_t i = 0; i < %s->len; i++) %s(&%s->data[i]);\n", r, drop_proc(c, inout e, elem), r) }
		fmt.sbprintf(inout b, "\t%s->len = 0;\n", r)
	case .Clone:
		x := borrowed(c, body, inout e, arg)
		elem := c.types.all[made].elem
		from := target if kind_of(c, arg.type) == .Ref else arg.type
		if kind_of(c, from) == .String { fmt.sbprintf(inout b, "\t%s = odin_own(%s.data, %s.len, %s);\n", d, x, x, at); return }
		if kind_of(c, made) != .Dynamic || needs_drop(c, elem) {
			if kind_of(c, from) == .Slice {
				fmt.sbprintf(inout b, "\t{{ %s from = %s; %s = (%s){{odin_alloc(from.len, sizeof(%s), %s), from.len, from.len}}; for (int64_t i = 0; i < from.len; i++) %s.data[i] = %s(&from.data[i], %s); }}\n",
					ctype(c, from), x, d, ctype(c, made), ctype(c, elem), at, d, clone_proc(c, inout e, elem), at)
			} else { fmt.sbprintf(inout b, "\t%s = %s(&%s, %s);\n", d, clone_proc(c, inout e, made), x, at) }
			return
		}
		fmt.sbprintf(inout b, "\t{{ %s from = %s; %s to = {{odin_alloc(from.len, sizeof(%s), %s), from.len, from.len}}; if (from.len > 0) memcpy(to.data, from.data, (size_t)from.len*sizeof(%s)); %s = to; }}\n",
			ctype(c, from), x, ctype(c, made), ctype(c, elem), at, ctype(c, elem), d)
	case .Make:
		if kind_of(c, made) == .Map {
			fmt.sbprintf(inout b, "\t%s = (%s){{}};\n", d, ctype(c, made))
			if count > 0 { fmt.sbprintf(inout b, "\todin_map_reserve(&%s.m, (int64_t)%s, sizeof(%s), %s);\n", d, operand(c, body, inout e, arg), entry_name(c, made), at) }
			return
		}
		length := fmt.aprintf("(int64_t)%s", operand(c, body, inout e, arg)) if count > 0 else String("0")
		capacity := fmt.aprintf("(int64_t)%s", operand(c, body, inout e, operand_at(body, s.args, 1))) if count > 1 else String("len")
		fmt.sbprintf(inout b, "\t{{ int64_t len = %s, cap = %s; if (len < 0 || cap < len) odin_panic(\"invalid length or capacity\", %s); %s = (%s){{odin_alloc(cap, sizeof(%s), %s), len, cap}}; }}\n",
			length, capacity, at, d, ctype(c, made), ctype(c, c.types.all[made].elem), at)
	case .New:
		fmt.sbprintf(inout b, "\t%s = odin_alloc(1, sizeof(%s), %s);\n", d, ctype(c, c.types.all[made].elem), at)
		if count > 0 { fmt.sbprintf(inout b, "\t*%s = %s;\n", d, operand(c, body, inout e, arg)) }
	case .Free:   fmt.sbprintf(inout b, "\todin_free(%s);\n", operand(c, body, inout e, arg))
	case .Delete: if arg.kind == .Move { fmt.sbprintf(inout b, "\t%s(&%s);\n", drop_proc(c, inout e, arg.type), operand(c, body, inout e, arg)) }
	case .Raw_Data:
		fmt.sbprintf(inout b, "\t%s = (%s)%s.data;\n", d, ctype(c, made), borrowed(c, body, inout e, arg))
	case .Min, .Max:
		x, y := operand(c, body, inout e, arg), operand(c, body, inout e, operand_at(body, s.args, 1))
		fmt.sbprintf(inout b, "\t%s = %s;\n", d, pick(c, arg.type, x, y, s.builtin == .Min))
	case .Clamp:
		x, lo, hi := operand(c, body, inout e, arg), operand(c, body, inout e, operand_at(body, s.args, 1)), operand(c, body, inout e, operand_at(body, s.args, 2))
		fmt.sbprintf(inout b, "\t{{ %s floor = %s; %s = %s; }}\n", ctype(c, arg.type), pick(c, arg.type, x, lo, false), d, pick(c, arg.type, "floor", hi, true))
	case .Abs:
		x := operand(c, body, inout e, arg)
		if kind_of(c, arg.type) == .Float { fmt.sbprintf(inout b, "\t%s = %s <= 0 ? 0 - %s : %s;\n", d, x, x, x) } else {
			fmt.sbprintf(inout b, "\t%s = %s < 0 ? (%s)(0 - (uint64_t)%s) : %s;\n", d, x, ctype(c, arg.type), x, x)
		}
	case .Panic:  fmt.sbprintf(inout b, "\todin_panic_string(\"\", %s, %s);\n", operand(c, body, inout e, arg), at)
	case .Assert: fmt.sbprintf(inout b, "\todin_panic_string(\"assertion failed\", %s, %s);\n", operand(c, body, inout e, arg), at)
	case .Exit:   fmt.sbprintf(inout b, "\tfflush(stdout);\n\t_Exit((int)%s);\n", operand(c, body, inout e, arg))
	case .Spawn:  emit_spawn(c, body, inout e, inout b, s, d, at)
	case .To_String:
		x := borrowed(c, body, inout e, arg)
		if kind_of(c, arg.type) == .Cstring { fmt.sbprintf(inout b, "\t{{ const char *from = %s; %s = odin_own(from, from != nullptr ? (int64_t)strlen(from) : 0, %s); }}\n", x, d, at) } else {
			fmt.sbprintf(inout b, "\t%s = odin_own(%s.data, %s.len, %s);\n", d, x, x, at)
		}
	case .Print, .Text, .Print_To: emit_print(c, body, inout e, inout b, s, d, at)
	}
}

@(private)
emit_print :: proc(c: Checker, body: Body, inout e: Emitter, inout b: strings.Builder, s: Stmt, d, at: string) {
	source := c.exprs[s.expr]
	strings.write_string(inout b, "\t{ odin_text t = {};")
	first := 1 if s.builtin == .Print_To else 0
	for i in first..<int(s.args.count) {
		o := operand_at(body, s.args, i)
		if i > first && source.spaced { strings.write_string(inout b, " odin_puts(&t, \" \");") }
		id := c.types.all[o.type].elem if kind_of(c, o.type) == .Ref else o.type
		t := c.types.all[id]
		x := borrowed(c, body, inout e, o)
		written := arg_at(c, source.args, i)
		f, verb := written.format, written.verb
		if f.width > 0 { strings.write_string(inout b, " { size_t at = t.len;") }
		switch verb {
		case 'x', 'X', 'o':
			negative := fmt.aprintf("%s < 0", x) if t.signed || t.kind == .Rune else String("false")
			fmt.sbprintf(inout b, " odin_put_base(&t, %s, (uint64_t)%s, \"%%\" PRI%c64);", negative, x, rune(verb))
		case 'd': fmt.sbprintf(inout b, " odin_put_%sint(&t, %s);", "u" if t.kind != .Rune && !t.signed else "", x)
		case 'c': fmt.sbprintf(inout b, " odin_put_rune(&t, (int32_t)%s);", x)
		case 'f': fmt.sbprintf(inout b, " odin_put_fixed(&t, %s, %d);", x, f.precision if f.precision >= 0 else 3)
		case:
			if verb == 'v' && f.precision >= 0 { fmt.sbprintf(inout b, " odin_put_digits(&t, %s, %d);", x, f.precision) } else { fmt.sbprintf(inout b, " %s", show(c, inout e, id, x, false)) }
		}
		if f.width > 0 { fmt.sbprintf(inout b, " odin_pad(&t, at, %d, %s, %s); }}", f.width, "true" if f.zero else "false", "true" if f.left else "false") }
	}
	if source.index == 1 { strings.write_string(inout b, " odin_puts(&t, \"\\n\");") }
	#partial switch s.builtin {
	case .Text: fmt.sbprintf(inout b, " %s = odin_text_owned(&t); }}\n", d)
	case .Print_To:
		r := operand(c, body, inout e, operand_at(body, s.args, 0))
		fmt.sbprintf(inout b, " odin_text_append(&t, &%s->data, &%s->len, &%s->cap, %s); }}\n", r, r, r, at)
	case: fmt.sbprintf(inout b, " odin_show(&t, %s); }}\n", "stderr" if source.flag else "stdout")
	}
}

// The smaller or larger of two numbers; a number rather than NaN.
// C has no literal for it. The bits below the one that makes it quiet are kept.
@(private="file")
not_a_number :: proc(v: f64, single: bool) -> String {
	bits, quiet, payload, name := math.f64_bits(v), u64(1)<<51, u64(1)<<51-1, "__builtin_nan"
	negative := bits>>63 != 0
	if single { bits, quiet, payload = bits>>29, 1<<22, 1<<22-1 } // not by a conversion, which would make it a quiet one
	rest := bits & payload
	if bits&quiet == 0 { name, rest = "__builtin_nans", max(rest, 1) } // all zero would be an infinity
	text: [dynamic]u8
	fmt.append_uint(inout text, rest, 16)
	return fmt.aprintf("(%s%s%s(\"0x%s\"))", "-" if negative else "", name, "f" if single else "", String(sink text))
}

@(private)
pick :: proc(c: Checker, t: Type_Id, x, y: string, smaller: bool) -> String {
	number := fmt.aprintf(" || %s != %s", y, y) if kind_of(c, t) == .Float else String{}
	return fmt.aprintf("%s %s %s%s ? %s : %s", x, "<=" if smaller else ">=", y, number, x, y)
}

@(private)
borrowed :: proc(c: Checker, body: Body, inout e: Emitter, o: Operand) -> String {
	return fmt.aprintf("(*%s)", operand(c, body, inout e, o)) if kind_of(c, o.type) == .Ref else operand(c, body, inout e, o)
}

// Boxes the arguments and runs `entry` on a new thread, which owns them from then on.
@(private)
emit_spawn :: proc(c: Checker, body: Body, inout e: Emitter, inout b: strings.Builder, s: Stmt, d, at: string) {
	entry := operand_at(body, s.args, 0)
	t := c.types.all[entry.type]
	name := fmt.aprintf("odin_run__of__%s__end", t.cname)
	box, load: strings.Builder
	need(c, inout e, entry.type)
	fmt.sbprintf(inout box, "typedef struct {{ %s entry;", t.cname)
	for i in 0..<int(t.params.count) {
		p := param_of(c.types, entry.type, i)
		need(c, inout e, p.type)
		fmt.sbprintf(inout box, " %s a%d;", ctype(c, p.type), i)
		fmt.sbprintf(inout load, "%sbox.a%d", ", " if i > 0 else "", i)
	}
	fmt.sbprintf(inout box, " }} %s_box;\n", name)
	add(inout e, .Proto, name, fmt.aprintf("%sstatic void %s(void *arg);\n", strings.finish(sink box), name))
	add(inout e, .Func, name, fmt.aprintf("static void %s(void *arg) {{\n\t%s_box box = *(%s_box *)arg;\n\todin_free(arg);\n\t%s(%s);\n}}\n", name, name, name, callable(c, entry.type, "box.entry"), strings.finish(sink load)))
	fmt.sbprintf(inout b, "\todin_nil_check(%s != nullptr, %s);\n", operand(c, body, inout e, entry), at)
	fmt.sbprintf(inout b, "\t{{ %s_box *box = odin_alloc(1, sizeof *box, %s); *box = (%s_box){{", name, at, name)
	for i in 0..<int(s.args.count) { fmt.sbprintf(inout b, "%s%s", ", " if i > 0 else "", operand(c, body, inout e, operand_at(body, s.args, i))) }
	fmt.sbprintf(inout b, "}}; %s = odin_spawn(%s, box, %s); }}\n", d, name, at)
}

// Per-type helpers.

// The procedure destroying a value of an owned type, given its address.
@(private)
drop_proc :: proc(c: Checker, inout e: Emitter, id: Type_Id) -> String {
	t := c.types.all[id]
	if t.kind == .Thread { return "odin_join" }
	name := fmt.aprintf("odin_drop__of__%s__end", t.cname)
	if is_added(e, .Proto, name) { return name }
	need(c, inout e, id)
	head := fmt.aprintf("static void %s(%s *p)", name, ctype(c, id))
	add(inout e, .Proto, name, fmt.aprintf("%s;\n", head))
	b: strings.Builder
	fmt.sbprintf(inout b, "%s {{\n", head)
	#partial switch t.kind {
	case .Dynamic:
		if needs_drop(c, t.elem) { fmt.sbprintf(inout b, "\tfor (int64_t i = 0; i < p->len; i++) %s(&p->data[i]);\n", drop_proc(c, inout e, t.elem)) }
		fmt.sbprintf(inout b, "\todin_free(p->data);\n\t*p = (%s){{}};\n", ctype(c, id))
	case .Map:
		if needs_drop(c, t.key) || needs_drop(c, t.elem) { fmt.sbprintf(inout b, "\t%s(p);\n", drop_entries(c, inout e, id)) }
		fmt.sbprintf(inout b, "\todin_map_free(&p->m);\n\t*p = (%s){{}};\n", ctype(c, id))
	case .Array: fmt.sbprintf(inout b, "\tfor (int64_t i = 0; i < %d; i++) %s(&p->v[i]);\n", t.count, drop_proc(c, inout e, t.elem))
	case .Struct, .Tuple:
		for i := int(t.fields.count) - 1; i >= 0; i -= 1 {
			f := field_of(c.types, id, i)
			if needs_drop(c, f.type) { fmt.sbprintf(inout b, "\t%s(&p->%s);\n", drop_proc(c, inout e, f.type), field_name(c, id, i)) }
		}
	case .Union:
		strings.write_string(inout b, "\tswitch (p->tag) {\n")
		for i in 0..<int(t.variants.count) {
			v := variant_of(c.types, id, i)
			if needs_drop(c, v) { fmt.sbprintf(inout b, "\tcase %d: %s(&p->u.v%d); break;\n", i if t.no_nil else i+1, drop_proc(c, inout e, v), i) }
		}
		strings.write_string(inout b, "\t}\n")
	}
	strings.write_string(inout b, "}\n")
	add(inout e, .Func, name, strings.finish(sink b))
	return name
}

// Destroys the keys and values of a map, not its table.
@(private)
drop_entries :: proc(c: Checker, inout e: Emitter, id: Type_Id) -> String {
	t := c.types.all[id]
	name := fmt.aprintf("odin_drop_entries__of__%s__end", t.cname)
	if is_added(e, .Proto, name) { return name }
	need(c, inout e, id)
	head := fmt.aprintf("static void %s(%s *p)", name, ctype(c, id))
	add(inout e, .Proto, name, fmt.aprintf("%s;\n", head))
	b: strings.Builder
	entry := entry_name(c, id)
	fmt.sbprintf(inout b, "%s {{\n\tfor (int64_t i = 0; (i = odin_map_next(&p->m, i, sizeof(%s))) >= 0; i++) {{\n\t\t%s *entry = &((%s *)p->m.data)[i];\n", head, entry, entry, entry)
	if needs_drop(c, t.key) { fmt.sbprintf(inout b, "\t\t%s(&entry->key);\n", drop_proc(c, inout e, t.key)) }
	if needs_drop(c, t.elem) { fmt.sbprintf(inout b, "\t\t%s(&entry->value);\n", drop_proc(c, inout e, t.elem)) }
	strings.write_string(inout b, "\t}\n}\n")
	add(inout e, .Func, name, strings.finish(sink b))
	return name
}

// The procedure making a value of an owned type that shares nothing with the one at the given address.
@(private)
clone_proc :: proc(c: Checker, inout e: Emitter, id: Type_Id) -> String {
	t := c.types.all[id]
	name := fmt.aprintf("odin_clone__of__%s__end", t.cname)
	if is_added(e, .Proto, name) { return name }
	need(c, inout e, id)
	head := fmt.aprintf("static %s %s(const %s *p, const char *file, int line)", ctype(c, id), name, ctype(c, id))
	add(inout e, .Proto, name, fmt.aprintf("%s;\n", head))
	b: strings.Builder
	fmt.sbprintf(inout b, "%s {{\n\t%s to = *p;\n", head, ctype(c, id))
	one :: proc(c: Checker, inout e: Emitter, t: Type_Id, from: string) -> String {
		return fmt.aprintf("%s(&%s, file, line)", clone_proc(c, inout e, t), from) if needs_drop(c, t) else String(from)
	}
	#partial switch t.kind {
	case .Dynamic:
		if t.text { strings.write_string(inout b, "\tto = odin_own(p->data, p->len, file, line);\n") } else {
			fmt.sbprintf(inout b, "\tto.data = odin_alloc(p->len, sizeof(%s), file, line);\n\tto.cap = p->len;\n\tfor (int64_t i = 0; i < p->len; i++) to.data[i] = %s;\n", ctype(c, t.elem), one(c, inout e, t.elem, "p->data[i]"))
		}
	case .Map:
		entry := entry_name(c, id)
		fmt.sbprintf(inout b, "\tto = (%s){{}};\n\todin_map_reserve(&to.m, p->m.len, sizeof(%s), file, line);\n\tfor (int64_t i = 0; (i = odin_map_next(&p->m, i, sizeof(%s))) >= 0; i++) {{\n\t\tconst %s *entry = &((const %s *)p->m.data)[i];\n\t\t%s *value = %s(&to, %s, file, line);\n\t\t*value = %s;\n\t}}\n",
			ctype(c, id), entry, entry, entry, entry, ctype(c, t.elem), map_put(c, inout e, id), one(c, inout e, t.key, "entry->key"), one(c, inout e, t.elem, "entry->value"))
	case .Array: fmt.sbprintf(inout b, "\tfor (int64_t i = 0; i < %d; i++) to.v[i] = %s;\n", t.count, one(c, inout e, t.elem, "p->v[i]"))
	case .Struct, .Tuple:
		for i in 0..<int(t.fields.count) {
			f, field := field_of(c.types, id, i), field_name(c, id, i)
			if needs_drop(c, f.type) { fmt.sbprintf(inout b, "\tto.%s = %s;\n", field, one(c, inout e, f.type, fmt.aprintf("p->%s", field))) }
		}
	case .Union:
		strings.write_string(inout b, "\tswitch (p->tag) {\n")
		for i in 0..<int(t.variants.count) {
			v := variant_of(c.types, id, i)
			if needs_drop(c, v) { fmt.sbprintf(inout b, "\tcase %d: to.u.v%d = %s; break;\n", i if t.no_nil else i+1, i, one(c, inout e, v, fmt.aprintf("p->u.v%d", i))) }
		}
		strings.write_string(inout b, "\t}\n")
	}
	strings.write_string(inout b, "\treturn to;\n}\n")
	add(inout e, .Func, name, strings.finish(sink b))
	return name
}

// Maps. A key is looked for with a value of its own type, except that a `String` is looked for with
// any text.
@(private)
probe_ctype :: proc(c: Checker, m: Type_Id) -> String {
	key := c.types.all[m].key
	return String("odin_string") if c.types.all[key].text else ctype(c, key)
}

@(private)
probe :: proc(c: Checker, body: Body, inout e: Emitter, m: Type_Id, o: Operand) -> String {
	x := borrowed(c, body, inout e, o)
	t := c.types.all[o.type].elem if kind_of(c, o.type) == .Ref else o.type
	if c.types.all[t].text { return fmt.aprintf("(odin_string){{%s.data, %s.len}}", x, x) }
	return x
}

// Expressions mixing `x` into the hash `h`, and comparing `x` with `y`.
@(private)
hash_of :: proc(c: Checker, inout e: Emitter, id: Type_Id, x: string) -> String {
	t := c.types.all[id]
	#partial switch t.kind {
	case .String, .Dynamic: return fmt.aprintf("odin_hash_bytes(h, %s.data, %s.len)", x, x)
	case .Pointer, .Multi_Pointer, .Rawptr: return fmt.aprintf("odin_hash_word(h, (uint64_t)(uintptr_t)%s)", x)
	case .Array, .Struct:
		name := fmt.aprintf("odin_hash__of__%s__end", t.cname)
		if is_added(e, .Proto, name) { return fmt.aprintf("%s(h, &%s)", name, x) }
		need(c, inout e, id)
		head := fmt.aprintf("static uint64_t %s(uint64_t h, const %s *p)", name, ctype(c, id))
		add(inout e, .Proto, name, fmt.aprintf("%s;\n", head))
		b: strings.Builder
		fmt.sbprintf(inout b, "%s {{\n\t(void)p;\n", head)
		if t.kind == .Array { fmt.sbprintf(inout b, "\tfor (int64_t i = 0; i < %d; i++) h = %s;\n", t.count, hash_of(c, inout e, t.elem, "p->v[i]")) } else {
			for i in 0..<int(t.fields.count) { fmt.sbprintf(inout b, "\th = %s;\n", hash_of(c, inout e, field_of(c.types, id, i).type, fmt.aprintf("p->%s", field_name(c, id, i)))) }
		}
		strings.write_string(inout b, "\treturn h;\n}\n")
		add(inout e, .Func, name, strings.finish(sink b))
		return fmt.aprintf("%s(h, &%s)", name, x)
	}
	return fmt.aprintf("odin_hash_word(h, (uint64_t)%s)", x)
}

@(private)
same_key :: proc(c: Checker, inout e: Emitter, id: Type_Id, x, y: string) -> String {
	t := c.types.all[id]
	#partial switch t.kind {
	case .String, .Dynamic: return fmt.aprintf("odin_same_bytes(%s.data, %s.len, %s.data, %s.len)", x, x, y, y)
	case .Array, .Struct:
		name := fmt.aprintf("odin_same__of__%s__end", t.cname)
		if is_added(e, .Proto, name) { return fmt.aprintf("%s(&%s, &%s)", name, x, y) }
		need(c, inout e, id)
		head := fmt.aprintf("static bool %s(const %s *p, const %s *q)", name, ctype(c, id), ctype(c, id))
		add(inout e, .Proto, name, fmt.aprintf("%s;\n", head))
		b: strings.Builder
		fmt.sbprintf(inout b, "%s {{\n\t(void)p; (void)q;\n", head)
		if t.kind == .Array { fmt.sbprintf(inout b, "\tfor (int64_t i = 0; i < %d; i++) if (!(%s)) return false;\n", t.count, same_key(c, inout e, t.elem, "p->v[i]", "q->v[i]")) } else {
			for i in 0..<int(t.fields.count) {
				field := field_name(c, id, i)
				fmt.sbprintf(inout b, "\tif (!(%s)) return false;\n", same_key(c, inout e, field_of(c.types, id, i).type, fmt.aprintf("p->%s", field), fmt.aprintf("q->%s", field)))
			}
		}
		strings.write_string(inout b, "\treturn true;\n}\n")
		add(inout e, .Func, name, strings.finish(sink b))
		return fmt.aprintf("%s(&%s, &%s)", name, x, y)
	}
	return fmt.aprintf("%s == %s", x, y)
}

// The procedure giving the number of the entry of a key, or -1.
@(private)
map_find :: proc(c: Checker, inout e: Emitter, id: Type_Id) -> String {
	t := c.types.all[id]
	name := fmt.aprintf("odin_map_find__of__%s__end", t.cname)
	if is_added(e, .Proto, name) { return name }
	need(c, inout e, id)
	head := fmt.aprintf("static int64_t %s(const %s *p, %s key)", name, ctype(c, id), probe_ctype(c, id))
	add(inout e, .Proto, name, fmt.aprintf("%s;\n", head))
	entry := entry_name(c, id)
	add(inout e, .Func, name, fmt.aprintf("%s {{\n\tif (p->m.len == 0) return -1;\n\tuint64_t h = ODIN_HASH_START;\n\th = odin_hash_end(%s);\n\tfor (uint64_t at = h;; at++) {{\n\t\tint64_t i = p->m.index[at & (p->m.slots-1)];\n\t\tif (i == 0) return -1;\n\t\tconst %s *entry = &((const %s *)p->m.data)[i-1];\n\t\tif (entry->hash == h && %s) return i-1;\n\t}}\n}}\n",
		head, hash_of(c, inout e, t.key, "key"), entry, entry, same_key(c, inout e, t.key, "entry->key", "key")))
	return name
}

// The procedure giving the address of the value of a key, which it puts in with a zero value if there
// is none. The map owns the key from then on.
@(private)
map_put :: proc(c: Checker, inout e: Emitter, id: Type_Id) -> String {
	t := c.types.all[id]
	name := fmt.aprintf("odin_map_put__of__%s__end", t.cname)
	if is_added(e, .Proto, name) { return name }
	need(c, inout e, id)
	head := fmt.aprintf("static %s *%s(%s *p, %s key, const char *file, int line)", ctype(c, t.elem), name, ctype(c, id), ctype(c, t.key))
	add(inout e, .Proto, name, fmt.aprintf("%s;\n", head))
	b: strings.Builder
	entry := entry_name(c, id)
	given := "(odin_string){key.data, key.len}" if c.types.all[t.key].text else "key"
	fmt.sbprintf(inout b, "%s {{\n\tint64_t at = %s(p, %s);\n\tif (at >= 0) {{", head, map_find(c, inout e, id), given)
	if needs_drop(c, t.key) { fmt.sbprintf(inout b, " %s(&key);", drop_proc(c, inout e, t.key)) }
	fmt.sbprintf(inout b, " return &((%s *)p->m.data)[at].value; }}\n\tuint64_t h = ODIN_HASH_START;\n\th = odin_hash_end(%s);\n\tat = odin_map_add(&p->m, h, sizeof(%s), file, line);\n\t%s *entry = &((%s *)p->m.data)[at];\n\t*entry = (%s){{.hash = h, .key = key}};\n\treturn &entry->value;\n}}\n",
		entry, hash_of(c, inout e, t.key, "key"), entry, entry, entry, entry)
	add(inout e, .Func, name, strings.finish(sink b))
	return name
}

// A statement appending the text of `x` to the buffer `t`.
@(private)
show :: proc(c: Checker, inout e: Emitter, id: Type_Id, x: string, nested: bool) -> String {
	t := c.types.all[id]
	#partial switch t.kind {
	case .Bool:    return fmt.aprintf("odin_put_bool(&t, %s);", x)
	case .Int:     return fmt.aprintf("odin_put_%sint(&t, %s);", "" if t.signed else "u", x)
	case .Rune:    return fmt.aprintf("odin_put_rune(&t, %s);", x)
	case .Float:   return fmt.aprintf("odin_put_float(&t, %s, %s);", x, "true" if t.bits == 32 else "false")
	case .String:  return fmt.aprintf("odin_put_%s(&t, %s);", "quoted" if nested else "string", x)
	case .Cstring: return fmt.aprintf("odin_put_cstring(&t, %s);", x)
	case .Pointer, .Multi_Pointer, .Rawptr: return fmt.aprintf("odin_put_pointer(&t, (uint64_t)(uintptr_t)%s);", x)
	case .Proc:   return fmt.aprintf("odin_puts(&t, %s != nullptr ? \"proc\" : \"nil\");", x)
	case .Thread: return "odin_puts(&t, \"Thread\");"
	}
	// Only unions and maps pass on whether they are part of something larger.
	if t.text { return fmt.aprintf("odin_put_%s(&t, (odin_string){{%s.data, %s.len}});", "quoted" if nested else "string", x, x) }
	name := fmt.aprintf("odin_show%s__of__%s__end", "_nested" if nested && (t.kind == .Union || t.kind == .Map) else "", t.cname)
	call := fmt.aprintf("{{ %s v = %s; %s(&t, &v); }}", ctype(c, id), x, name)
	if is_added(e, .Proto, name) { return call }
	need(c, inout e, id)
	head := fmt.aprintf("static void %s(odin_text *text, const %s *p)", name, ctype(c, id))
	add(inout e, .Proto, name, fmt.aprintf("%s;\n", head))
	// The body fills a buffer `t` of its own so that nested calls look the same everywhere.
	b: strings.Builder
	fmt.sbprintf(inout b, "%s {{\n\todin_text t = *text;\n", head)
	list :: proc(n, elem: string) -> String {
		return fmt.aprintf("\todin_puts(&t, \"[\");\n\tfor (int64_t i = 0; i < %s; i++) {{ if (i > 0) odin_puts(&t, \", \"); %s }}\n\todin_puts(&t, \"]\");\n", n, elem)
	}
	#partial switch t.kind {
	case .Array:           strings.write_string(inout b, list(fmt.aprintf("%d", t.count), show(c, inout e, t.elem, "p->v[i]", true)))
	case .Slice, .Dynamic: strings.write_string(inout b, list("p->len", show(c, inout e, t.elem, "p->data[i]", true)))
	case .Map:
		n := entry_name(c, id)
		is_set := kind_of(c, t.elem) == .Struct && c.types.all[t.elem].fields.count == 0
		key := show(c, inout e, t.key, "entry->key", false)
		value := String{} if is_set else fmt.aprintf("odin_puts(&t, \"=\"); %s", show(c, inout e, t.elem, "entry->value", nested))
		fmt.sbprintf(inout b, "\todin_puts(&t, \"map[\");\n\tbool any = false;\n\tfor (int64_t i = 0; (i = odin_map_next(&p->m, i, sizeof(%s))) >= 0; i++) {{\n\t\tconst %s *entry = &((const %s *)p->m.data)[i];\n\t\tif (any) odin_puts(&t, \", \");\n\t\tany = true;\n\t\t%s\n\t\t%s\n\t}}\n\todin_puts(&t, \"]\");\n",
			n, n, n, key, value)
	case .Struct, .Tuple:
		fmt.sbprintf(inout b, "\todin_puts(&t, \"%s{{\");\n", quoted(t.name if t.kind == .Struct && t.name != "struct{...}" else ""))
		for i in 0..<int(t.fields.count) {
			f := field_of(c.types, id, i)
			fmt.sbprintf(inout b, "\todin_puts(&t, \"%s%s = \"); %s\n", ", " if i > 0 else "", quoted(f.name), show(c, inout e, f.type, fmt.aprintf("p->%s", field_name(c, id, i)), true))
		}
		strings.write_string(inout b, "\todin_puts(&t, \"}\");\n")
	case .Union:
		strings.write_string(inout b, "\tswitch (p->tag) {\n")
		for i in 0..<int(t.variants.count) {
			fmt.sbprintf(inout b, "\tcase %d: %s break;\n", i if t.no_nil else i+1, show(c, inout e, variant_of(c.types, id, i), fmt.aprintf("p->u.v%d", i), nested))
		}
		strings.write_string(inout b, "\tdefault: odin_puts(&t, \"nil\");\n\t}\n")
	case .Enum:
		strings.write_string(inout b, "\tswitch (*p) {\n")
		seen: map[Wide]bool
		for i in 0..<int(t.members.count) {
			m := member_of(c.types, id, i)
			if m.value in seen { continue }
			seen[m.value] = true
			fmt.sbprintf(inout b, "\tcase %s: odin_puts(&t, \"%s\"); break;\n", integer(m.value), quoted(m.name))
		}
		fmt.sbprintf(inout b, "\tdefault: odin_puts(&t, \"%%!(BAD ENUM VALUE=\"); odin_put_%s*p); odin_puts(&t, \")\");\n\t}}\n", "int(&t, (int64_t)" if t.signed else "uint(&t, (uint64_t)")
	}
	strings.write_string(inout b, "\t*text = t;\n}\n")
	add(inout e, .Func, name, strings.finish(sink b))
	return call
}
