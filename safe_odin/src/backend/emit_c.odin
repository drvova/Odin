package backend

import "core:fmt"
import "core:math"
import "core:strings"

@(private)
Emitter :: struct {
	sink:    ^Sink,
	m:       ^Module,
	pkg:     ^Package,
	out:     Fragment,
	seen:    map[string]bool, // "<what> <cname>"
	pending: [dynamic]^Type,  // mentioned types whose definitions are still to be emitted
	maps:    [dynamic]^Type,  // the same for the entries of maps
	body:    ^Body,
	b:       strings.Builder,
}

@(private)
lower_to_c :: proc(sink: ^Sink, m: ^Module) -> Fragment {
	e := Emitter{sink = sink, m = m, pkg = m.info.pkg}
	for b in m.bodies { emit_proc(&e, b, false) }
	for entity in m.info.order {
		if entity.kind != .Global || entity.pkg != e.pkg { continue }
		need(&e, entity.type)
		add(&e, .Global, entity.cname, fmt.aprintf("static %s %s = {{}};\n", ctype(entity.type), entity.cname))
	}
	if m.init != nil {
		m.init.name = fmt.aprintf("%s__%s", m.info.cname, m.init.name)
		emit_proc(&e, m.init, true)
		add(&e, .Init, m.init.name, "")
	}
	for inst in m.info.insts { if inst.is_foreign { emit_foreign(&e, inst) } }
	if main := find_main(m.info); main != nil { add(&e, .Main, main.cname, "") }
	for t in tests_of(m.info) { add(&e, .Test, t.cname, "", t.name) }
	finish_types(&e)

	for &it in e.out.items { it.name, it.text = unplace_text(e.pkg, it.name), unplace_text(e.pkg, it.text) }
	return e.out
}

@(private)
finish_types :: proc(e: ^Emitter) {
	for len(e.pending) > 0 || len(e.maps) > 0 {
		if len(e.pending) > 0 { need(e, pop(&e.pending)); continue }
		m := pop(&e.maps)
		need(e, m.key)
		need(e, m.elem)
		add(e, .Type, entry_name(m), fmt.aprintf("typedef struct {{ uint64_t hash; %s key; %s value; }} %s;\n", ctype(m.key), ctype(m.elem), entry_name(m)))
	}
}

// The entries of a map are a type of their own, so a map may hold what holds the map.
@(private)
entry_name :: proc(m: ^Type) -> string { return fmt.aprintf("odin_entry__of__%s__end", m.cname) }

@(private)
add :: proc(e: ^Emitter, s: Section, name, text: string, note := "", origin := 0) {
	key := fmt.aprintf("%d %s", int(s), name)
	if e.seen[key] { return }
	e.seen[key] = true
	append(&e.out.items, Item{section = s, name = name, text = text, note = note, origin = origin})
}

// Types.

@(private)
ctype :: proc(t: ^Type) -> string {
	#partial switch t.kind {
	case .Void:    return "void"
	case .Bool:    return "bool"
	case .Int, .Enum: return fmt.aprintf("%sint%d_t", "" if t.signed else "u", t.bits)
	case .Rune:    return "int32_t"
	case .Float:   return "float" if t.bits == 32 else "double"
	case .String:  return "odin_string"
	case .Cstring: return "const char *"
	case .Rawptr:  return "void *"
	case .Thread:  return "odin_thread"
	case .Pointer, .Multi_Pointer, .Ref: return fmt.aprintf("%s *", ctype(t.elem) if t.elem.kind != .Void else "void")
	}
	return t.cname
}

@(private)
is_aggregate :: proc(t: ^Type) -> bool {
	#partial switch t.kind {
	case .Array, .Slice, .Dynamic, .Map, .Struct, .Tuple, .Union, .String: return true
	}
	return false
}

// Makes a name usable behind a pointer, and its definition available by the end of the fragment.
@(private)
mention :: proc(e: ^Emitter, t: ^Type) {
	#partial switch t.kind {
	case .Pointer, .Multi_Pointer, .Ref: mention(e, t.elem); return
	case .Proc: need(e, t); return
	case .Array, .Slice, .Dynamic, .Map, .Struct, .Tuple, .Union:
		if t.text { return } // the runtime defines it
	case: return
	}
	if !e.seen[fmt.tprintf("0 %s", t.cname)] {
		add(e, .Fwd, t.cname, fmt.aprintf("typedef struct %s %s;\n", t.cname, t.cname))
		append(&e.pending, t)
	}
}

// Makes a type complete: everything it contains by value is defined before it.
@(private)
need :: proc(e: ^Emitter, t: ^Type) {
	#partial switch t.kind {
	case .Pointer, .Multi_Pointer, .Ref: mention(e, t); return
	case .Proc:
		key := fmt.aprintf("proc %s", t.cname)
		if e.seen[key] { return }
		e.seen[key] = true
		b := strings.builder_make()
		mention(e, t.result)
		fmt.sbprintf(&b, "typedef %s (*%s)(", ctype(t.result), t.cname)
		for p, i in t.params {
			mention(e, p.type)
			fmt.sbprintf(&b, "%s%s", ", " if i > 0 else "", param_ctype(p))
		}
		strings.write_string(&b, "void);\n" if len(t.params) == 0 else ");\n")
		add(e, .Fwd, t.cname, strings.to_string(b))
		return
	case .Array, .Slice, .Dynamic, .Map, .Struct, .Tuple, .Union:
		if t.text { return } // the runtime defines it
	case: return
	}
	key := fmt.aprintf("need %s", t.cname)
	if e.seen[key] { return }
	e.seen[key] = true
	if !e.seen[fmt.tprintf("0 %s", t.cname)] { add(e, .Fwd, t.cname, fmt.aprintf("typedef struct %s %s;\n", t.cname, t.cname)) }
	b := strings.builder_make()
	fmt.sbprintf(&b, "struct %s {{", t.cname)
	#partial switch t.kind {
	case .Slice, .Dynamic:
		mention(e, t.elem)
		fmt.sbprintf(&b, " %s *data; int64_t len%s; ", ctype(t.elem), ", cap" if t.kind == .Dynamic else "")
	case .Map:
		mention(e, t.key)
		mention(e, t.elem)
		append(&e.maps, t)
		strings.write_string(&b, " odin_map m; ")
	case .Array:
		need(e, t.elem)
		fmt.sbprintf(&b, " %s v[%d]; ", ctype(t.elem), max(t.count, 1))
	case .Struct, .Tuple:
		for f, i in t.fields {
			need(e, f.type)
			fmt.sbprintf(&b, " %s %s;", ctype(f.type), field_name(t, i))
		}
		strings.write_string(&b, " " if len(t.fields) > 0 else " uint8_t empty; ")
	case .Union:
		strings.write_string(&b, " int64_t tag; union {")
		for v, i in t.variants {
			need(e, v)
			fmt.sbprintf(&b, " %s v%d;", ctype(v), i)
		}
		strings.write_string(&b, " } u; ")
	}
	strings.write_string(&b, "};\n")
	add(e, .Type, t.cname, strings.to_string(b))
}

@(private)
field_name :: proc(t: ^Type, i: int) -> string { return fmt.aprintf("f%d", i) if t.kind == .Tuple else fmt.aprintf("f_%s", component(t.fields[i].name)) }

// `inout` and larger `in` parameters are borrowed, so they arrive as pointers.
@(private)
param_ctype :: proc(p: Param) -> string {
	if p.mode == .Inout || p.mode != .Sink && !is_scalar(p.type) { return fmt.aprintf("%s *", ctype(p.type)) }
	return ctype(p.type)
}

// Foreign procedures. Each is reached through a thunk in a file of its own, where C's names cannot
// collide with the runtime's. The thunk of a vendored procedure sees the C source itself, so the C
// compiler checks the call against the real declaration.

@(private)
foreign_ctype :: proc(t: ^Type) -> string {
	#partial switch t.kind {
	case .Pointer, .Multi_Pointer, .Rawptr: return "void *"
	case .Proc: return "odin_fn"
	}
	return ctype(t)
}

@(private)
emit_foreign :: proc(e: ^Emitter, inst: ^Proc_Inst) {
	origin := 0 if !inst.vendored else inst.c_source+1 if inst.c_source >= 0 else -1
	params, passed, copies := strings.builder_make(), strings.builder_make(), strings.builder_make()
	types := Emitter{pkg = e.pkg}
	c_name :: proc(e: ^Emitter, t: ^Type) -> string { return t.entity.link_name if t.entity.link_name != "" else c_type_of(e.pkg, t.name) }
	same_layout :: proc(b: ^strings.Builder, e: ^Emitter, t: ^Type, c: string) {
		fmt.sbprintf(b, "\tstatic_assert(sizeof(%s) == sizeof(%s) && alignof(%s) == alignof(%s), \"the layout of `%s` differs from its C declaration\");\n", c, ctype(t), c, ctype(t), t.name)
	}
	for p, i in inst.type.params {
		fmt.sbprintf(&params, "%s%s odin_p%d", ", " if i > 0 else "", foreign_ctype(p.type), i)
		if i > 0 { strings.write_string(&passed, ", ") }
		if p.type.kind == .Struct {
			need(&types, p.type)
			c := c_name(e, p.type)
			same_layout(&copies, e, p.type, c)
			fmt.sbprintf(&copies, "\t%s odin_a%d; memcpy(&odin_a%d, &odin_p%d, sizeof odin_a%d);\n", c, i, i, i, i)
			fmt.sbprintf(&passed, "odin_a%d", i)
		} else { fmt.sbprintf(&passed, "%sodin_p%d", "(void *)" if origin > 0 && (is_raw(p.type) || p.type.kind == .Proc) else "", i) }
	}
	if len(inst.type.params) == 0 { strings.write_string(&params, "void") }
	r := inst.type.result
	result, args := foreign_ctype(r), strings.to_string(params)
	add(e, .Proto, inst.cname, fmt.aprintf("%s %s(%s);\n", result, inst.cname, args))
	b := strings.builder_make()
	if origin <= 0 { fmt.sbprintf(&b, "extern %s %s(%s);\n", result, inst.link_name, args) }
	fmt.sbprintf(&b, "%s %s(%s) {{\n%s", result, inst.cname, args, strings.to_string(copies))
	call := fmt.aprintf("%s(%s)", inst.link_name, strings.to_string(passed))
	switch {
	case r.kind == .Void: fmt.sbprintf(&b, "\t%s;\n", call)
	case r.kind == .Struct:
		need(&types, r)
		c := c_name(e, r)
		same_layout(&b, e, r, c)
		fmt.sbprintf(&b, "\t%s odin_c = %s;\n\t%s odin_r; memcpy(&odin_r, &odin_c, sizeof odin_r);\n\treturn odin_r;\n", c, call, ctype(r))
	case r.kind == .Proc: fmt.sbprintf(&b, "\treturn (odin_fn)%s;\n", call)
	case is_raw(r) && origin > 0: fmt.sbprintf(&b, "\treturn (void *)%s;\n", call)
	case: fmt.sbprintf(&b, "\treturn %s;\n", call)
	}
	strings.write_string(&b, "}\n")

	// Both files spell out the structs that travel between them.
	for p in inst.type.params { need(e, p.type) }
	need(e, r)
	finish_types(&types)
	for section in ([]Section{.Fwd, .Type}) {
		for it in types.out.items { if it.section == section { add(e, .Foreign, fmt.aprintf("%d %v %s", origin, section, it.name), it.text, origin = origin) } }
	}
	add(e, .Foreign, inst.cname, strings.to_string(b), inst.link_name, origin)
}

// Procedures.

@(private)
signature :: proc(e: ^Emitter, body: ^Body) -> string {
	b := strings.builder_make()
	fmt.sbprintf(&b, "static %s %s(", ctype(body.locals[RETURN].type), body.name)
	for i in 1..=body.params { fmt.sbprintf(&b, "%s%s _%d", ", " if i > 1 else "", ctype(body.locals[i].type), i) }
	strings.write_string(&b, "void)" if body.params == 0 else ")")
	return strings.to_string(b)
}

@(private)
emit_proc :: proc(e: ^Emitter, body: ^Body, is_init: bool) {
	e.body = body
	e.b = strings.builder_make()
	head := signature(e, body)
	for l in body.locals { need(e, l.type) }
	add(e, .Proto, body.name, fmt.aprintf("%s;\n", head))
	if body.inst != nil { fmt.sbprintf(&e.b, "// %s\n", body.inst.name) }
	fmt.sbprintf(&e.b, "%s {{\n", head)
	for l, i in body.locals {
		if i >= 1 && i <= body.params || l.type.kind == .Void { continue }
		fmt.sbprintf(&e.b, "\t%s _%d = {{}};", ctype(l.type), i)
		if l.name != "" && i > 0 { fmt.sbprintf(&e.b, " // %s", l.name) }
		strings.write_string(&e.b, "\n")
	}
	reachable := reachable_blocks(body)
	for block, i in body.blocks {
		if !reachable[i] { continue }
		fmt.sbprintf(&e.b, "bb%d:;\n", i)
		for s in block.stmts { emit_stmt(e, s) }
		emit_terminator(e, block.term)
	}
	strings.write_string(&e.b, "}\n")
	add(e, .Func, body.name, strings.to_string(e.b))
}

@(private)
emit_terminator :: proc(e: ^Emitter, t: Terminator) {
	b := &e.b
	switch t.kind {
	case .Goto:   fmt.sbprintf(b, "\tgoto bb%d;\n", int(t.targets[0]))
	case .Branch: fmt.sbprintf(b, "\tif (%s) goto bb%d; else goto bb%d;\n", operand(e, t.cond), int(t.targets[0]), int(t.targets[1]))
	case .Switch:
		fmt.sbprintf(b, "\tswitch (%s) {{\n", operand(e, t.cond))
		for v, i in t.values { fmt.sbprintf(b, "\tcase %d: goto bb%d;\n", v, int(t.targets[i])) }
		fmt.sbprintf(b, "\tdefault: goto bb%d;\n\t}}\n", int(t.targets[len(t.targets)-1]))
	case .Return: fmt.sbprintf(b, "\treturn%s;\n", " _0" if e.body.locals[RETURN].type.kind != .Void else "")
	case .Unreachable, .Missing_Return, .None: strings.write_string(b, "\tabort();\n")
	}
}

@(private)
location :: proc(e: ^Emitter, s: Span) -> string {
	pkg := e.pkg
	if e.body.inst != nil { pkg = e.body.inst.pkg }
	if pkg.library { return fmt.aprintf("\"%s\", %d", quoted(strings.concatenate({pkg.rel, "/", s.file[strings.last_index_any(s.file, "/\\")+1:]})), locate(e.sink^, s.file, s.start).line) }
	full := strings.concatenate({pkg.rel, "/" if pkg.rel != "" else "", s.file[strings.last_index_any(s.file, "/\\")+1:]})
	return fmt.aprintf("\"%s%s\", %d", DIR, quoted(strings.trim_prefix(full, home_prefix(e.pkg))), locate(e.sink^, s.file, s.start).line)
}

// The inside of a C string literal. Placeholders cannot appear in it: `_` and control bytes are escaped.
@(private)
quoted :: proc(s: string) -> string {
	b := strings.builder_make()
	for c in transmute([]byte)s {
		switch c {
		case '"', '\\', '?', '_', 0..=31, 127..=255: fmt.sbprintf(&b, "\\%03o", c)
		case: strings.write_byte(&b, c)
		}
	}
	return strings.to_string(b)
}

@(private)
place :: proc(e: ^Emitter, p: Place) -> string {
	s := fmt.aprintf("_%d", int(p.local)) if p.local != GLOBAL else p.global.cname
	t := e.body.locals[p.local].type if p.local != GLOBAL else p.global.type
	for proj in p.proj {
		switch proj.kind {
		case .Deref:   s = fmt.aprintf("(*%s)", s)
		case .Field:   s = fmt.aprintf("%s.%s", s, field_name(t, proj.index))
		case .Payload: s = fmt.aprintf("%s.u.v%d", s, proj.index)
		case .Key, .Value:
			s = fmt.aprintf("((%s *)%s.m.data)[_%d].%s", entry_name(t), s, int(proj.local), "key" if proj.kind == .Key else "value")
		case .Index:
			#partial switch t.kind {
			case .Array:         s = fmt.aprintf("%s.v[_%d]", s, int(proj.local))
			case .Multi_Pointer: s = fmt.aprintf("%s[_%d]", s, int(proj.local))
			case:                s = fmt.aprintf("%s.data[_%d]", s, int(proj.local))
			}
		}
		t = project_type(t, proj)
	}
	return s
}

@(private)
integer :: proc(v: i128) -> string {
	if v == i128(min(i64)) { return "(-9223372036854775807ll - 1)" }
	return fmt.aprintf("%dull" if v > i128(max(i64)) else "%dll", v)
}

@(private)
operand :: proc(e: ^Emitter, o: Operand) -> string {
	switch o.kind {
	case .Copy, .Move: return place(e, o.place)
	case .Proc:
		if o.inst.is_foreign { return fmt.aprintf("(%s)%s", ctype(o.type), o.inst.cname) }
		return o.inst.cname
	case .Const:
		v := o.value
		#partial switch v.kind {
		case .Const_Int:   return fmt.aprintf("(%s)%s", ctype(o.type), integer(v.int_val))
		case .Const_Bool:  return "true" if v.flag else "false"
		case .Const_Float:
			b: [64]byte
			text := fmt.bprintf(b[:], "%.17e", v.flt_val)
			if math.is_nan(v.flt_val) || math.is_inf(v.flt_val) { return fmt.aprintf("(%s)(%s1e999)", ctype(o.type), "-" if v.flt_val < 0 else "") }
			return fmt.aprintf("(%s)%s", ctype(o.type), text)
		case .Const_String:
			if o.type.kind == .Cstring { return fmt.aprintf("\"%s\"", quoted(v.str_val)) }
			return fmt.aprintf("(odin_string){{(const uint8_t *)\"%s\", %d}}", quoted(v.str_val), len(v.str_val))
		}
		// zero
		need(e, o.type)
		if is_aggregate(o.type) { return fmt.aprintf("(%s){{}}", ctype(o.type)) }
		#partial switch o.type.kind {
		case .Pointer, .Multi_Pointer, .Rawptr, .Cstring, .Proc, .Thread: return "nullptr"
		case .Bool: return "false"
		}
		return fmt.aprintf("(%s)0", ctype(o.type))
	}
	return ""
}

// Raw pointers may be nil; everything else that is dereferenced is a live borrow.
@(private)
check_pointers :: proc(e: ^Emitter, p: Place, span: Span) {
	t := e.body.locals[p.local].type if p.local != GLOBAL else p.global.type
	for proj, i in p.proj {
		if proj.kind == .Deref && t.kind == .Pointer || proj.kind == .Index && t.kind == .Multi_Pointer {
			fmt.sbprintf(&e.b, "\todin_nil_check(%s != nullptr, %s);\n", place(e, {p.local, p.global, p.proj[:i]}), location(e, span))
		}
		t = project_type(t, proj)
	}
}

@(private)
emit_stmt :: proc(e: ^Emitter, s: Stmt) {
	b := &e.b
	acc: [dynamic]Access
	accesses_of(s, &acc)
	for a in acc { if a.kind != .Dead { check_pointers(e, a.place, s.span) } }
	switch s.kind {
	case .Assign: emit_assign(e, s)
	case .Dead:
	case .Drop:
		t := place_type(e.body, s.place)
		fmt.sbprintf(b, "\t%s(&%s);\n", drop_proc(e, t), place(e, s.place))
	case .Bounds_Check:
		t := place_type(e.body, s.place)
		n := fmt.aprintf("%d", t.count) if t.kind == .Array else fmt.aprintf("%s.len", place(e, s.place))
		if s.args[0].type.signed { fmt.sbprintf(b, "\todin_bounds_check((int64_t)%s, %s, %s);\n", operand(e, s.args[0]), n, location(e, s.span)) } else {
			fmt.sbprintf(b, "\todin_bounds_check_unsigned((uint64_t)%s, %s, %s);\n", operand(e, s.args[0]), n, location(e, s.span))
		}
	case .Call:
		strings.write_string(b, "\t")
		if s.has_place { fmt.sbprintf(b, "%s = ", place(e, s.place)) }
		foreign_call := s.callee.kind == .Proc && s.callee.inst.is_foreign
		if s.callee.kind == .Proc { fmt.sbprintf(b, "%s(", s.callee.inst.cname) } else {
			fmt.sbprintf(b, "(odin_nil_check(%s != nullptr, %s), %s)(", operand(e, s.callee), location(e, s.span), operand(e, s.callee))
		}
		for o, i in s.args {
			if i > 0 { strings.write_string(b, ", ") }
			if foreign_call && o.type.kind == .Proc { strings.write_string(b, "(odin_fn)") }
			strings.write_string(b, operand(e, o))
		}
		strings.write_string(b, ");\n")
	case .Builtin: emit_builtin(e, s)
	}
}

@(private)
emit_assign :: proc(e: ^Emitter, s: Stmt) {
	b := &e.b
	v := s.value
	if v.type.kind == .Void { return }
	d := place(e, s.place)
	switch v.kind {
	case .Use:     fmt.sbprintf(b, "\t%s = %s;\n", d, operand(e, v.a))
	case .Unary:   fmt.sbprintf(b, "\t%s = %s;\n", d, unary(e, v))
	case .Binary:  fmt.sbprintf(b, "\t%s = %s;\n", d, binary(e, v, s.span))
	case .Cast:    fmt.sbprintf(b, "\t%s = %s;\n", d, cast_text(e, v))
	case .Ref, .Address: fmt.sbprintf(b, "\t%s = &%s;\n", d, place(e, v.place))
	case .Len, .Cap:
		is_map := place_type(e.body, v.place).kind == .Map
		fmt.sbprintf(b, "\t%s = %s%s.%s;\n", d, place(e, v.place), ".m" if is_map else "", "len" if v.kind == .Len else "cap")
	case .Next:
		m := place(e, v.place)
		fmt.sbprintf(b, "\t%s = odin_map_next(&%s.m, %s, sizeof(%s));\n", d, m, operand(e, v.a), entry_name(place_type(e.body, v.place)))
	case .Lookup:
		m, t := place(e, v.place), place_type(e.body, v.place)
		if v.missing == .Insert { fmt.sbprintf(b, "\t%s = %s(&%s, %s, %s);\n", d, map_put(e, t), m, operand(e, v.a), location(e, s.span)); return }
		fmt.sbprintf(b, "\t{{ int64_t at = %s(&%s, %s);", map_find(e, t), m, probe(e, t, v.a))
		if v.missing == .Panic { fmt.sbprintf(b, " if (at < 0) odin_panic(\"key not found in the map\", %s); %s = &((%s *)%s.m.data)[at].value; }}\n", location(e, s.span), d, entry_name(t), m) } else {
			missing := fmt.aprintf("odin_zero__of__%s__end", t.elem.cname)
			// Not `const`, so that it takes no room in the program's file. It is only lent to be read.
			add(e, .Proto, missing, fmt.aprintf("static %s %s;\n", ctype(t.elem), missing))
			fmt.sbprintf(b, " %s = at >= 0 ? &((%s *)%s.m.data)[at].value : (%s *)&%s; }}\n", d, entry_name(t), m, ctype(t.elem), missing)
		}
	case .Tag:     fmt.sbprintf(b, "\t%s = %s.tag;\n", d, place(e, v.place))
	case .Transmute:
		fmt.sbprintf(b, "\t{{ %s from = %s; static_assert(sizeof from == sizeof %s); memcpy(&%s, &from, sizeof from); }}\n", ctype(v.a.type), operand(e, v.a), d, d)
	case .Wrap:
		// The payload is copied in as bytes; the rest of the union stays zero.
		tag := v.index if v.type.no_nil else v.index+1
		fmt.sbprintf(b, "\t{{ %s from = %s; %s to = {{}}; to.tag = %d; memcpy(&to.u, &from, sizeof from); %s = to; }}\n", ctype(v.a.type), operand(e, v.a), ctype(v.type), tag, d)
	case .Aggregate:
		fmt.sbprintf(b, "\t%s = (%s){{", d, ctype(v.type))
		if v.type.kind == .Array && len(v.ops) > 0 { strings.write_string(b, "{") }
		for o, i in v.ops { fmt.sbprintf(b, "%s%s", ", " if i > 0 else "", operand(e, o)) }
		if v.type.kind == .Array && len(v.ops) > 0 { strings.write_string(b, "}") }
		strings.write_string(b, "};\n")
	case .Slice:
		t := place_type(e.body, v.place)
		base := place(e, v.place)
		data, n := fmt.aprintf("%s.data", base), fmt.aprintf("%s.len", base)
		#partial switch t.kind {
		case .Array: data, n = fmt.aprintf("%s.v", base), fmt.aprintf("%d", t.count)
		case .Multi_Pointer: data, n = base, "INT64_MAX"
		}
		bound :: proc(e: ^Emitter, o: Operand, span: Span) -> string {
			if o.type.signed || o.type.bits < 64 { return fmt.aprintf("(int64_t)%s", operand(e, o)) }
			return fmt.aprintf("odin_slice_bound(%s, %s)", operand(e, o), location(e, span))
		}
		lo := bound(e, v.a, s.span) if v.has_a else "0"
		hi := bound(e, v.b, s.span) if v.has_b else n
		element := "const uint8_t" if t.kind == .String else ctype(t.elem)
		// Adding even zero to a null pointer is undefined, and an empty array has one.
		fmt.sbprintf(b, "\t{{ int64_t lo = %s, hi = %s; %s *data = %s; odin_slice_check(lo, hi, %s, %s); %s = (%s){{data != nullptr ? data + lo : data, hi - lo}}; }}\n",
			lo, hi, element, data, n, location(e, s.span), d, ctype(v.type))
	}
}

@(private)
unary :: proc(e: ^Emitter, v: Rvalue) -> string {
	a := operand(e, v.a)
	t := ctype(v.type)
	#partial switch v.op {
	case .Not: return fmt.aprintf("!%s", a)
	case .Xor: return fmt.aprintf("(%s)~(uint64_t)%s", t, a)
	}
	if v.type.kind == .Float { return fmt.aprintf("-%s", a) }
	return fmt.aprintf("(%s)(0 - (uint64_t)%s)", t, a)
}

@(private)
binary :: proc(e: ^Emitter, v: Rvalue, span: Span) -> string {
	x, y := operand(e, v.a), operand(e, v.b)
	t := v.a.type
	c := ctype(v.type)
	#partial switch v.op {
	case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq:
		op := op_text(v.op)
		if t.kind == .String { return fmt.aprintf("odin_compare(%s, %s) %s 0", x, y, op) }
		return fmt.aprintf("%s %s %s", x, op, y)
	}
	if t.kind == .Float { return fmt.aprintf("(%s)(%s %s %s)", c, x, op_text(v.op), y) }
	// Unsigned arithmetic wraps where signed arithmetic would be undefined.
	at := location(e, span)
	lo, _ := int_range(t)
	#partial switch v.op {
	case .Add, .Sub, .Mul, .And, .Or: return fmt.aprintf("(%s)((uint64_t)%s %s (uint64_t)%s)", c, x, op_text(v.op), y)
	case .Xor:     return fmt.aprintf("(%s)((uint64_t)%s ^ (uint64_t)%s)", c, x, y)
	case .And_Not: return fmt.aprintf("(%s)((uint64_t)%s & ~(uint64_t)%s)", c, x, y)
	case .Quo:     return fmt.aprintf("(%s)odin_div(%s, %s, %s, %s)", c, x, y, integer(lo), at) if t.signed else fmt.aprintf("(%s)odin_udiv(%s, %s, %s)", c, x, y, at)
	case .Mod:     return fmt.aprintf("(%s)odin_mod(%s, %s, %s, %s)", c, x, y, integer(lo), at) if t.signed else fmt.aprintf("(%s)odin_umod(%s, %s, %s)", c, x, y, at)
	case .Mod_Mod: return fmt.aprintf("(%s)odin_mod_mod(%s, %s, %s, %s)", c, x, y, integer(lo), at) if t.signed else fmt.aprintf("(%s)odin_umod(%s, %s, %s)", c, x, y, at)
	case .Shl, .Shr:
		n := fmt.aprintf("odin_shift_count(%s, %s)", y, at) if v.b.type.signed else y
		f := "odin_shl" if v.op == .Shl else "odin_sar" if t.signed else "odin_shr"
		return fmt.aprintf("(%s)%s(%s%s, %s, %d)", c, f, "(uint64_t)" if v.op == .Shl else "", x, n, t.bits)
	}
	return ""
}

@(private)
cast_text :: proc(e: ^Emitter, v: Rvalue) -> string {
	a := operand(e, v.a)
	from, to := v.a.type, v.type
	c := ctype(to)
	if to.kind == .String && from.kind == .Slice { return fmt.aprintf("(odin_string){{%s.data, %s.len}}", a, a) }
	if from.kind == .Float && to.kind != .Float {
		lo, hi := int_range(to)
		if to.kind == .Rune || to.signed {
			if to.kind == .Rune { lo, hi = i128(min(i32)), i128(max(i32)) }
			return fmt.aprintf("(%s)odin_float_to_int(%s, %.1f, %.1f, %s, %s)", c, a, f64(lo), f64(hi+1), integer(lo), integer(hi))
		}
		return fmt.aprintf("(%s)odin_float_to_uint(%s, %.1f, %s)", c, a, f64(hi+1), integer(hi))
	}
	if to.kind == .Int && is_pointer(from) { return fmt.aprintf("(%s)(uintptr_t)%s", c, a) }
	if is_pointer(to) && from.kind == .Int { return fmt.aprintf("(%s)(uintptr_t)%s", c, a) }
	return fmt.aprintf("(%s)%s", c, a)
}

@(private)
is_pointer :: proc(t: ^Type) -> bool {
	#partial switch t.kind {
	case .Pointer, .Multi_Pointer, .Rawptr, .Cstring: return true
	}
	return false
}

@(private)
emit_builtin :: proc(e: ^Emitter, s: Stmt) {
	b := &e.b
	at := location(e, s.span)
	d := place(e, s.place) if s.has_place else ""
	#partial switch s.builtin {
	case .Append:
		r := operand(e, s.args[0])
		c := ctype(s.args[0].type.elem.elem)
		fmt.sbprintf(b, "\t%s->data = odin_grow(%s->data, %s->len, &%s->cap, %d, sizeof(%s), %s);\n", r, r, r, r, len(s.args)-1, c, at)
		for o in s.args[1:] { fmt.sbprintf(b, "\t%s->data[%s->len++] = %s;\n", r, r, operand(e, o)) }
	case .Pop:
		r := operand(e, s.args[0])
		fmt.sbprintf(b, "\tif (%s->len == 0) odin_panic(\"pop from an empty array\", %s);\n\t%s = %s->data[--%s->len];\n", r, at, d, r, r)
	case .Contains:
		t := s.args[0].type.elem
		fmt.sbprintf(b, "\t%s = %s(%s, %s) >= 0;\n", d, map_find(e, t), operand(e, s.args[0]), probe(e, t, s.args[1]))
	case .Map_Set:
		t := s.args[0].type.elem
		v := ctype(t.elem)
		fmt.sbprintf(b, "\t{{ %s value = %s; %s *to = %s(%s, %s, %s);", v, operand(e, s.args[2]), v, map_put(e, t), operand(e, s.args[0]), operand(e, s.args[1]), at)
		if needs_drop(t.elem) { fmt.sbprintf(b, " %s(to);", drop_proc(e, t.elem)) }
		strings.write_string(b, " *to = value; }\n")
	case .Delete_Key:
		t := s.args[0].type.elem
		m, entry := operand(e, s.args[0]), entry_name(t)
		result := place_type(e.body, s.place)
		fmt.sbprintf(b, "\t{{ int64_t at = %s(%s, %s); %s = (%s){{}}; if (at >= 0) {{ %s *entry = &((%s *)%s->m.data)[at]; %s = (%s){{entry->key, entry->value}}; *entry = (%s){{}}; odin_map_removed(&%s->m); }} }}\n",
			map_find(e, t), m, probe(e, t, s.args[1]), d, ctype(result), entry, entry, m, d, ctype(result), entry, m)
	case .Clear:
		r := operand(e, s.args[0])
		if t := s.args[0].type.elem; t.kind == .Map {
			if needs_drop(t.key) || needs_drop(t.elem) { fmt.sbprintf(b, "\t%s(%s);\n", drop_entries(e, t), r) }
			fmt.sbprintf(b, "\todin_map_clear(&%s->m, sizeof(%s));\n", r, entry_name(t))
			return
		}
		elem := s.args[0].type.elem.elem
		if needs_drop(elem) { fmt.sbprintf(b, "\tfor (int64_t i = 0; i < %s->len; i++) %s(&%s->data[i]);\n", r, drop_proc(e, elem), r) }
		fmt.sbprintf(b, "\t%s->len = 0;\n", r)
	case .Clone:
		x := borrowed(e, s.args[0])
		t := place_type(e.body, s.place)
		c := ctype(t.elem) if t.elem != nil else ""
		from := s.args[0].type.elem if s.args[0].type.kind == .Ref else s.args[0].type
		if from.kind == .String { fmt.sbprintf(b, "\t%s = odin_own(%s.data, %s.len, %s);\n", d, x, x, at); return }
		if t.kind != .Dynamic || needs_drop(t.elem) {
			if from.kind == .Slice {
				fmt.sbprintf(b, "\t{{ %s from = %s; %s = (%s){{odin_alloc(from.len, sizeof(%s), %s), from.len, from.len}}; for (int64_t i = 0; i < from.len; i++) %s.data[i] = %s(&from.data[i], %s); }}\n",
					ctype(from), x, d, ctype(t), c, at, d, clone_proc(e, t.elem), at)
			} else { fmt.sbprintf(b, "\t%s = %s(&%s, %s);\n", d, clone_proc(e, t), x, at) }
			return
		}
		fmt.sbprintf(b, "\t{{ %s from = %s; %s to = {{odin_alloc(from.len, sizeof(%s), %s), from.len, from.len}}; if (from.len > 0) memcpy(to.data, from.data, (size_t)from.len*sizeof(%s)); %s = to; }}\n",
			ctype(from), x, ctype(t), c, at, c, d)
	case .Make:
		t := place_type(e.body, s.place)
		if t.kind == .Map {
			fmt.sbprintf(b, "\t%s = (%s){{}};\n", d, ctype(t))
			if len(s.args) > 0 { fmt.sbprintf(b, "\todin_map_reserve(&%s.m, (int64_t)%s, sizeof(%s), %s);\n", d, operand(e, s.args[0]), entry_name(t), at) }
			return
		}
		n := fmt.aprintf("(int64_t)%s", operand(e, s.args[0])) if len(s.args) > 0 else "0"
		cap := fmt.aprintf("(int64_t)%s", operand(e, s.args[1])) if len(s.args) > 1 else "len"
		fmt.sbprintf(b, "\t{{ int64_t len = %s, cap = %s; if (len < 0 || cap < len) odin_panic(\"invalid length or capacity\", %s); %s = (%s){{odin_alloc(cap, sizeof(%s), %s), len, cap}}; }}\n",
			n, cap, at, d, ctype(t), ctype(t.elem), at)
	case .New:
		fmt.sbprintf(b, "\t%s = odin_alloc(1, sizeof(%s), %s);\n", d, ctype(place_type(e.body, s.place).elem), at)
		if len(s.args) > 0 { fmt.sbprintf(b, "\t*%s = %s;\n", d, operand(e, s.args[0])) }
	case .Free:   fmt.sbprintf(b, "\todin_free(%s);\n", operand(e, s.args[0]))
	case .Delete: if s.args[0].kind == .Move { fmt.sbprintf(b, "\t%s(&%s);\n", drop_proc(e, s.args[0].type), operand(e, s.args[0])) }
	case .Raw_Data:
		fmt.sbprintf(b, "\t%s = (%s)%s.data;\n", d, ctype(place_type(e.body, s.place)), borrowed(e, s.args[0]))
	case .Min, .Max:
		x, y := operand(e, s.args[0]), operand(e, s.args[1])
		fmt.sbprintf(b, "\t%s = %s;\n", d, pick(s.args[0].type, x, y, s.builtin == .Min))
	case .Clamp:
		x, lo, hi := operand(e, s.args[0]), operand(e, s.args[1]), operand(e, s.args[2])
		t := s.args[0].type
		fmt.sbprintf(b, "\t{{ %s floor = %s; %s = %s; }}\n", ctype(t), pick(t, x, lo, false), d, pick(t, "floor", hi, true))
	case .Abs:
		x, t := operand(e, s.args[0]), s.args[0].type
		if t.kind == .Float { fmt.sbprintf(b, "\t%s = %s <= 0 ? 0 - %s : %s;\n", d, x, x, x) } else { fmt.sbprintf(b, "\t%s = %s < 0 ? (%s)(0 - (uint64_t)%s) : %s;\n", d, x, ctype(t), x, x) }
	case .Panic:  fmt.sbprintf(b, "\todin_panic_string(\"\", %s, %s);\n", operand(e, s.args[0]), at)
	case .Assert: fmt.sbprintf(b, "\todin_panic_string(\"assertion failed\", %s, %s);\n", operand(e, s.args[0]), at)
	case .Exit:   fmt.sbprintf(b, "\tfflush(stdout);\n\t_Exit((int)%s);\n", operand(e, s.args[0]))
	case .Spawn:  emit_spawn(e, s, d, at)
	case .To_String:
		x := borrowed(e, s.args[0])
		if s.args[0].type.kind == .Cstring { fmt.sbprintf(b, "\t{{ const char *from = %s; %s = odin_own(from, from != nullptr ? (int64_t)strlen(from) : 0, %s); }}\n", x, d, at) } else {
			fmt.sbprintf(b, "\t%s = odin_own(%s.data, %s.len, %s);\n", d, x, x, at)
		}
	case .Print, .Text, .Print_To:
		strings.write_string(b, "\t{ odin_text t = {};")
		first := 1 if s.builtin == .Print_To else 0
		for o, i in s.args {
			if i < first { continue }
			if i > first && s.expr.spaced { strings.write_string(b, " odin_puts(&t, \" \");") }
			t := o.type.elem if o.type.kind == .Ref else o.type
			x := borrowed(e, o)
			f := s.expr.args[i].format
			if f.width > 0 { strings.write_string(b, " { size_t at = t.len;") }
			switch verb := s.expr.args[i].verb; verb {
			case 'x', 'X', 'o':
				negative := fmt.aprintf("%s < 0", x) if t.signed || t.kind == .Rune else "false"
				fmt.sbprintf(b, " odin_put_base(&t, %s, (uint64_t)%s, \"%%\" PRI%c64);", negative, x, rune(verb))
			case 'd': fmt.sbprintf(b, " odin_put_%sint(&t, %s);", "u" if t.kind != .Rune && !t.signed else "", x)
			case 'c': fmt.sbprintf(b, " odin_put_rune(&t, (int32_t)%s);", x)
			case 'f': fmt.sbprintf(b, " odin_put_fixed(&t, %s, %d);", x, f.precision if f.precision >= 0 else 3)
			case:
				if verb == 'v' && f.precision >= 0 { fmt.sbprintf(b, " odin_put_digits(&t, %s, %d);", x, f.precision) } else { fmt.sbprintf(b, " %s", show(e, t, x, false)) }
			}
			if f.width > 0 { fmt.sbprintf(b, " odin_pad(&t, at, %d, %s, %s); }}", f.width, "true" if f.zero else "false", "true" if f.left else "false") }
		}
		if s.expr.index == 1 { strings.write_string(b, " odin_puts(&t, \"\\n\");") }
		#partial switch s.builtin {
		case .Text: fmt.sbprintf(b, " %s = odin_text_owned(&t); }}\n", d)
		case .Print_To:
			r := operand(e, s.args[0])
			fmt.sbprintf(b, " odin_text_append(&t, &%s->data, &%s->len, &%s->cap, %s); }}\n", r, r, r, at)
		case: fmt.sbprintf(b, " odin_show(&t, %s); }}\n", "stderr" if s.expr.flag else "stdout")
		}
	}
}

// The smaller or larger of two numbers; a number rather than NaN.
@(private)
pick :: proc(t: ^Type, x, y: string, smaller: bool) -> string {
	number := fmt.aprintf(" || %s != %s", y, y) if t.kind == .Float else ""
	return fmt.aprintf("%s %s %s%s ? %s : %s", x, "<" if smaller else ">", y, number, x, y)
}

@(private)
borrowed :: proc(e: ^Emitter, o: Operand) -> string { return fmt.aprintf("(*%s)", operand(e, o)) if o.type.kind == .Ref else operand(e, o) }

// Boxes the arguments and runs `entry` on a new thread, which owns them from then on.
@(private)
emit_spawn :: proc(e: ^Emitter, s: Stmt, d, at: string) {
	t := s.args[0].type
	name := fmt.aprintf("odin_run__of__%s__end", t.cname)
	box, load := strings.builder_make(), strings.builder_make()
	need(e, t)
	fmt.sbprintf(&box, "typedef struct {{ %s entry;", t.cname)
	for p, i in t.params {
		need(e, p.type)
		fmt.sbprintf(&box, " %s a%d;", ctype(p.type), i)
		fmt.sbprintf(&load, "%sbox.a%d", ", " if i > 0 else "", i)
	}
	fmt.sbprintf(&box, " }} %s_box;\n", name)
	add(e, .Proto, name, fmt.aprintf("%sstatic void %s(void *arg);\n", strings.to_string(box), name))
	add(e, .Func, name, fmt.aprintf("static void %s(void *arg) {{\n\t%s_box box = *(%s_box *)arg;\n\todin_free(arg);\n\tbox.entry(%s);\n}}\n", name, name, name, strings.to_string(load)))
	fmt.sbprintf(&e.b, "\todin_nil_check(%s != nullptr, %s);\n", operand(e, s.args[0]), at)
	fmt.sbprintf(&e.b, "\t{{ %s_box *box = odin_alloc(1, sizeof *box, %s); *box = (%s_box){{", name, at, name)
	for o, i in s.args { fmt.sbprintf(&e.b, "%s%s", ", " if i > 0 else "", operand(e, o)) }
	fmt.sbprintf(&e.b, "}}; %s = odin_spawn(%s, box, %s); }}\n", d, name, at)
}

// Per-type helpers.

// The procedure destroying a value of an owned type, given its address.
@(private)
drop_proc :: proc(e: ^Emitter, t: ^Type) -> string {
	if t.kind == .Thread { return "odin_join" }
	name := fmt.aprintf("odin_drop__of__%s__end", t.cname)
	if e.seen[fmt.tprintf("%d %s", int(Section.Proto), name)] { return name }
	need(e, t)
	head := fmt.aprintf("static void %s(%s *p)", name, ctype(t))
	add(e, .Proto, name, fmt.aprintf("%s;\n", head))
	b := strings.builder_make()
	fmt.sbprintf(&b, "%s {{\n", head)
	#partial switch t.kind {
	case .Dynamic:
		if needs_drop(t.elem) { fmt.sbprintf(&b, "\tfor (int64_t i = 0; i < p->len; i++) %s(&p->data[i]);\n", drop_proc(e, t.elem)) }
		fmt.sbprintf(&b, "\todin_free(p->data);\n\t*p = (%s){{}};\n", ctype(t))
	case .Map:
		if needs_drop(t.key) || needs_drop(t.elem) { fmt.sbprintf(&b, "\t%s(p);\n", drop_entries(e, t)) }
		fmt.sbprintf(&b, "\todin_map_free(&p->m);\n\t*p = (%s){{}};\n", ctype(t))
	case .Array: fmt.sbprintf(&b, "\tfor (int64_t i = 0; i < %d; i++) %s(&p->v[i]);\n", t.count, drop_proc(e, t.elem))
	case .Struct, .Tuple:
		#reverse for f, i in t.fields { if needs_drop(f.type) { fmt.sbprintf(&b, "\t%s(&p->%s);\n", drop_proc(e, f.type), field_name(t, i)) } }
	case .Union:
		strings.write_string(&b, "\tswitch (p->tag) {\n")
		for v, i in t.variants {
			if needs_drop(v) { fmt.sbprintf(&b, "\tcase %d: %s(&p->u.v%d); break;\n", i if t.no_nil else i+1, drop_proc(e, v), i) }
		}
		strings.write_string(&b, "\t}\n")
	}
	strings.write_string(&b, "}\n")
	add(e, .Func, name, strings.to_string(b))
	return name
}

// Destroys the keys and values of a map, not its table.
@(private)
drop_entries :: proc(e: ^Emitter, t: ^Type) -> string {
	name := fmt.aprintf("odin_drop_entries__of__%s__end", t.cname)
	if e.seen[fmt.tprintf("%d %s", int(Section.Proto), name)] { return name }
	need(e, t)
	head := fmt.aprintf("static void %s(%s *p)", name, ctype(t))
	add(e, .Proto, name, fmt.aprintf("%s;\n", head))
	b := strings.builder_make()
	fmt.sbprintf(&b, "%s {{\n\tfor (int64_t i = 0; (i = odin_map_next(&p->m, i, sizeof(%s))) >= 0; i++) {{\n\t\t%s *entry = &((%s *)p->m.data)[i];\n", head, entry_name(t), entry_name(t), entry_name(t))
	if needs_drop(t.key) { fmt.sbprintf(&b, "\t\t%s(&entry->key);\n", drop_proc(e, t.key)) }
	if needs_drop(t.elem) { fmt.sbprintf(&b, "\t\t%s(&entry->value);\n", drop_proc(e, t.elem)) }
	strings.write_string(&b, "\t}\n}\n")
	add(e, .Func, name, strings.to_string(b))
	return name
}

// The procedure making a value of an owned type that shares nothing with the one at the given address.
@(private)
clone_proc :: proc(e: ^Emitter, t: ^Type) -> string {
	name := fmt.aprintf("odin_clone__of__%s__end", t.cname)
	if e.seen[fmt.tprintf("%d %s", int(Section.Proto), name)] { return name }
	need(e, t)
	head := fmt.aprintf("static %s %s(const %s *p, const char *file, int line)", ctype(t), name, ctype(t))
	add(e, .Proto, name, fmt.aprintf("%s;\n", head))
	b := strings.builder_make()
	fmt.sbprintf(&b, "%s {{\n\t%s to = *p;\n", head, ctype(t))
	one :: proc(e: ^Emitter, t: ^Type, from: string) -> string { return fmt.aprintf("%s(&%s, file, line)", clone_proc(e, t), from) if needs_drop(t) else from }
	#partial switch t.kind {
	case .Dynamic:
		if t.text { strings.write_string(&b, "\tto = odin_own(p->data, p->len, file, line);\n") } else {
			fmt.sbprintf(&b, "\tto.data = odin_alloc(p->len, sizeof(%s), file, line);\n\tto.cap = p->len;\n\tfor (int64_t i = 0; i < p->len; i++) to.data[i] = %s;\n", ctype(t.elem), one(e, t.elem, "p->data[i]"))
		}
	case .Map:
		fmt.sbprintf(&b, "\tto = (%s){{}};\n\todin_map_reserve(&to.m, p->m.len, sizeof(%s), file, line);\n\tfor (int64_t i = 0; (i = odin_map_next(&p->m, i, sizeof(%s))) >= 0; i++) {{\n\t\tconst %s *entry = &((const %s *)p->m.data)[i];\n\t\t%s *value = %s(&to, %s, file, line);\n\t\t*value = %s;\n\t}}\n",
			ctype(t), entry_name(t), entry_name(t), entry_name(t), entry_name(t), ctype(t.elem), map_put(e, t), one(e, t.key, "entry->key"), one(e, t.elem, "entry->value"))
	case .Array: fmt.sbprintf(&b, "\tfor (int64_t i = 0; i < %d; i++) to.v[i] = %s;\n", t.count, one(e, t.elem, "p->v[i]"))
	case .Struct, .Tuple:
		for f, i in t.fields { if needs_drop(f.type) { fmt.sbprintf(&b, "\tto.%s = %s;\n", field_name(t, i), one(e, f.type, fmt.aprintf("p->%s", field_name(t, i)))) } }
	case .Union:
		strings.write_string(&b, "\tswitch (p->tag) {\n")
		for v, i in t.variants {
			if needs_drop(v) { fmt.sbprintf(&b, "\tcase %d: to.u.v%d = %s; break;\n", i if t.no_nil else i+1, i, one(e, v, fmt.aprintf("p->u.v%d", i))) }
		}
		strings.write_string(&b, "\t}\n")
	}
	strings.write_string(&b, "\treturn to;\n}\n")
	add(e, .Func, name, strings.to_string(b))
	return name
}

// Maps. A key is looked for with a value of its own type, except that a `String` is looked for with
// any text.

@(private)
probe_ctype :: proc(m: ^Type) -> string { return "odin_string" if m.key.text else ctype(m.key) }

@(private)
probe :: proc(e: ^Emitter, m: ^Type, o: Operand) -> string {
	x := borrowed(e, o)
	t := o.type.elem if o.type.kind == .Ref else o.type
	return fmt.aprintf("(odin_string){{%s.data, %s.len}}", x, x) if t.text else x
}

// Expressions mixing `x` into the hash `h`, and comparing `x` with `y`.
@(private)
hash_of :: proc(e: ^Emitter, t: ^Type, x: string) -> string {
	#partial switch t.kind {
	case .String: return fmt.aprintf("odin_hash_bytes(h, %s.data, %s.len)", x, x)
	case .Dynamic: return fmt.aprintf("odin_hash_bytes(h, %s.data, %s.len)", x, x)
	case .Pointer, .Multi_Pointer, .Rawptr: return fmt.aprintf("odin_hash_word(h, (uint64_t)(uintptr_t)%s)", x)
	case .Array, .Struct:
		name := fmt.aprintf("odin_hash__of__%s__end", t.cname)
		if e.seen[fmt.tprintf("%d %s", int(Section.Proto), name)] { return fmt.aprintf("%s(h, &%s)", name, x) }
		need(e, t)
		head := fmt.aprintf("static uint64_t %s(uint64_t h, const %s *p)", name, ctype(t))
		add(e, .Proto, name, fmt.aprintf("%s;\n", head))
		b := strings.builder_make()
		fmt.sbprintf(&b, "%s {{\n\t(void)p;\n", head)
		if t.kind == .Array { fmt.sbprintf(&b, "\tfor (int64_t i = 0; i < %d; i++) h = %s;\n", t.count, hash_of(e, t.elem, "p->v[i]")) } else {
			for f, i in t.fields { fmt.sbprintf(&b, "\th = %s;\n", hash_of(e, f.type, fmt.aprintf("p->%s", field_name(t, i)))) }
		}
		strings.write_string(&b, "\treturn h;\n}\n")
		add(e, .Func, name, strings.to_string(b))
		return fmt.aprintf("%s(h, &%s)", name, x)
	}
	return fmt.aprintf("odin_hash_word(h, (uint64_t)%s)", x)
}

@(private)
same_key :: proc(e: ^Emitter, t: ^Type, x, y: string) -> string {
	#partial switch t.kind {
	case .String, .Dynamic: return fmt.aprintf("odin_same_bytes(%s.data, %s.len, %s.data, %s.len)", x, x, y, y)
	case .Array, .Struct:
		name := fmt.aprintf("odin_same__of__%s__end", t.cname)
		if e.seen[fmt.tprintf("%d %s", int(Section.Proto), name)] { return fmt.aprintf("%s(&%s, &%s)", name, x, y) }
		need(e, t)
		head := fmt.aprintf("static bool %s(const %s *p, const %s *q)", name, ctype(t), ctype(t))
		add(e, .Proto, name, fmt.aprintf("%s;\n", head))
		b := strings.builder_make()
		fmt.sbprintf(&b, "%s {{\n\t(void)p; (void)q;\n", head)
		if t.kind == .Array { fmt.sbprintf(&b, "\tfor (int64_t i = 0; i < %d; i++) if (!(%s)) return false;\n", t.count, same_key(e, t.elem, "p->v[i]", "q->v[i]")) } else {
			for f, i in t.fields {
				field := field_name(t, i)
				fmt.sbprintf(&b, "\tif (!(%s)) return false;\n", same_key(e, f.type, fmt.aprintf("p->%s", field), fmt.aprintf("q->%s", field)))
			}
		}
		strings.write_string(&b, "\treturn true;\n}\n")
		add(e, .Func, name, strings.to_string(b))
		return fmt.aprintf("%s(&%s, &%s)", name, x, y)
	}
	return fmt.aprintf("%s == %s", x, y)
}

// The procedure giving the number of the entry of a key, or -1.
@(private)
map_find :: proc(e: ^Emitter, t: ^Type) -> string {
	name := fmt.aprintf("odin_map_find__of__%s__end", t.cname)
	if e.seen[fmt.tprintf("%d %s", int(Section.Proto), name)] { return name }
	need(e, t)
	head := fmt.aprintf("static int64_t %s(const %s *p, %s key)", name, ctype(t), probe_ctype(t))
	add(e, .Proto, name, fmt.aprintf("%s;\n", head))
	add(e, .Func, name, fmt.aprintf("%s {{\n\tif (p->m.len == 0) return -1;\n\tuint64_t h = ODIN_HASH_START;\n\th = odin_hash_end(%s);\n\tfor (uint64_t at = h;; at++) {{\n\t\tint64_t i = p->m.index[at & (p->m.slots-1)];\n\t\tif (i == 0) return -1;\n\t\tconst %s *entry = &((const %s *)p->m.data)[i-1];\n\t\tif (entry->hash == h && %s) return i-1;\n\t}}\n}}\n",
		head, hash_of(e, t.key, "key"), entry_name(t), entry_name(t), same_key(e, t.key, "entry->key", "key")))
	return name
}

// The procedure giving the address of the value of a key, which it puts in with a zero value if there
// is none. The map owns the key from then on.
@(private)
map_put :: proc(e: ^Emitter, t: ^Type) -> string {
	name := fmt.aprintf("odin_map_put__of__%s__end", t.cname)
	if e.seen[fmt.tprintf("%d %s", int(Section.Proto), name)] { return name }
	need(e, t)
	head := fmt.aprintf("static %s *%s(%s *p, %s key, const char *file, int line)", ctype(t.elem), name, ctype(t), ctype(t.key))
	add(e, .Proto, name, fmt.aprintf("%s;\n", head))
	b := strings.builder_make()
	given := "(odin_string){key.data, key.len}" if t.key.text else "key"
	fmt.sbprintf(&b, "%s {{\n\tint64_t at = %s(p, %s);\n\tif (at >= 0) {{", head, map_find(e, t), given)
	if needs_drop(t.key) { fmt.sbprintf(&b, " %s(&key);", drop_proc(e, t.key)) }
	fmt.sbprintf(&b, " return &((%s *)p->m.data)[at].value; }}\n\tuint64_t h = ODIN_HASH_START;\n\th = odin_hash_end(%s);\n\tat = odin_map_add(&p->m, h, sizeof(%s), file, line);\n\t%s *entry = &((%s *)p->m.data)[at];\n\t*entry = (%s){{.hash = h, .key = key}};\n\treturn &entry->value;\n}}\n",
		entry_name(t), hash_of(e, t.key, "key"), entry_name(t), entry_name(t), entry_name(t), entry_name(t))
	add(e, .Func, name, strings.to_string(b))
	return name
}

// A statement appending the text of `x` to the buffer `t`.
@(private)
show :: proc(e: ^Emitter, t: ^Type, x: string, nested: bool) -> string {
	#partial switch t.kind {
	case .Bool:    return fmt.aprintf("odin_put_bool(&t, %s);", x)
	case .Int:     return fmt.aprintf("odin_put_%sint(&t, %s);", "" if t.signed else "u", x)
	case .Rune:    return fmt.aprintf("odin_put_rune(&t, %s);", x)
	case .Float:   return fmt.aprintf("odin_put_float(&t, %s, %s);", x, "true" if t.bits == 32 else "false")
	case .String:  return fmt.aprintf("odin_put_%s(&t, %s);", "quoted" if nested else "string", x)
	case .Cstring: return fmt.aprintf("odin_put_cstring(&t, %s);", x)
	case .Pointer, .Multi_Pointer, .Rawptr: return fmt.aprintf("odin_put_pointer(&t, (uint64_t)(uintptr_t)%s);", x)
	case .Proc:    return fmt.aprintf("odin_puts(&t, %s != nullptr ? \"proc\" : \"nil\");", x)
	case .Thread:  return "odin_puts(&t, \"Thread\");"
	}
	// Only unions and maps pass on whether they are part of something larger.
	if t.text { return fmt.aprintf("odin_put_%s(&t, (odin_string){{%s.data, %s.len}});", "quoted" if nested else "string", x, x) }
	name := fmt.aprintf("odin_show%s__of__%s__end", "_nested" if nested && (t.kind == .Union || t.kind == .Map) else "", t.cname)
	call := fmt.aprintf("{{ %s v = %s; %s(&t, &v); }}", ctype(t), x, name)
	if e.seen[fmt.tprintf("%d %s", int(Section.Proto), name)] { return call }
	need(e, t)
	head := fmt.aprintf("static void %s(odin_text *text, const %s *p)", name, ctype(t))
	add(e, .Proto, name, fmt.aprintf("%s;\n", head))
	// The body fills a buffer `t` of its own so that nested calls look the same everywhere.
	b := strings.builder_make()
	fmt.sbprintf(&b, "%s {{\n\todin_text t = *text;\n", head)
	list :: proc(e: ^Emitter, b: ^strings.Builder, elem: ^Type, n, x: string) {
		fmt.sbprintf(b, "\todin_puts(&t, \"[\");\n\tfor (int64_t i = 0; i < %s; i++) {{ if (i > 0) odin_puts(&t, \", \"); %s }}\n\todin_puts(&t, \"]\");\n", n, show(e, elem, x, true))
	}
	#partial switch t.kind {
	case .Array:           list(e, &b, t.elem, fmt.aprintf("%d", t.count), "p->v[i]")
	case .Slice, .Dynamic: list(e, &b, t.elem, "p->len", "p->data[i]")
	case .Map:
		n := entry_name(t)
		is_set := t.elem.kind == .Struct && len(t.elem.fields) == 0
		fmt.sbprintf(&b, "\todin_puts(&t, \"map[\");\n\tbool any = false;\n\tfor (int64_t i = 0; (i = odin_map_next(&p->m, i, sizeof(%s))) >= 0; i++) {{\n\t\tconst %s *entry = &((const %s *)p->m.data)[i];\n\t\tif (any) odin_puts(&t, \", \");\n\t\tany = true;\n\t\t%s\n\t\t%s\n\t}}\n\todin_puts(&t, \"]\");\n",
			n, n, n, show(e, t.key, "entry->key", false), "" if is_set else fmt.aprintf("odin_puts(&t, \"=\"); %s", show(e, t.elem, "entry->value", nested)))
	case .Struct, .Tuple:
		fmt.sbprintf(&b, "\todin_puts(&t, \"%s{{\");\n", quoted(t.name) if t.kind == .Struct && t.name != "struct{...}" else "")
		for f, i in t.fields {
			fmt.sbprintf(&b, "\todin_puts(&t, \"%s%s = \"); %s\n", ", " if i > 0 else "", quoted(f.name), show(e, f.type, fmt.aprintf("p->%s", field_name(t, i)), true))
		}
		strings.write_string(&b, "\todin_puts(&t, \"}\");\n")
	case .Union:
		strings.write_string(&b, "\tswitch (p->tag) {\n")
		for v, i in t.variants { fmt.sbprintf(&b, "\tcase %d: %s break;\n", i if t.no_nil else i+1, show(e, v, fmt.aprintf("p->u.v%d", i), nested)) }
		strings.write_string(&b, "\tdefault: odin_puts(&t, \"nil\");\n\t}\n")
	case .Enum:
		strings.write_string(&b, "\tswitch (*p) {\n")
		seen: map[i128]bool
		for m in t.members {
			if seen[m.value] { continue }
			seen[m.value] = true
			fmt.sbprintf(&b, "\tcase %s: odin_puts(&t, \"%s\"); break;\n", integer(m.value), quoted(m.name))
		}
		fmt.sbprintf(&b, "\tdefault: odin_puts(&t, \"%%!(BAD ENUM VALUE=\"); odin_put_%s*p); odin_puts(&t, \")\");\n\t}}\n", "int(&t, (int64_t)" if t.signed else "uint(&t, (uint64_t)")
	}
	strings.write_string(&b, "\t*text = t;\n}\n")
	add(e, .Func, name, strings.to_string(b))
	return call
}
