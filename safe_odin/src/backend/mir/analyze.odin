package mir

import "core:fmt"

Access_Kind :: enum { Read, Move, Borrow, Borrow_Mut, Raw, Write, Drop, Dead }

Access :: struct {
	kind:  Access_Kind,
	place: Place,
	span:  Span,
	bound: bool, // looks at the length only, not at the elements
}

// Everything a statement does to places, in the order it happens.
accesses_of :: proc(s: Stmt, out: ^[dynamic]Access) {
	operand :: proc(o: Operand, out: ^[dynamic]Access) {
		#partial switch o.kind {
		case .Copy: append(out, Access{.Read, o.place, o.span, false})
		case .Move: append(out, Access{.Move, o.place, o.span, false})
		}
	}
	clear(out)
	switch s.kind {
	case .Assign:
		v := s.value
		switch v.kind {
		case .Use, .Unary, .Cast, .Transmute, .Wrap: operand(v.a, out)
		case .Binary: operand(v.a, out); operand(v.b, out)
		case .Slice:
			if v.has_a { operand(v.a, out) }
			if v.has_b { operand(v.b, out) }
			append(out, Access{.Borrow_Mut if v.mut else .Borrow, v.place, s.span, false})
		case .Lookup:
			operand(v.a, out)
			append(out, Access{.Borrow_Mut if v.mut else .Borrow, v.place, s.span, false})
		case .Next:
			operand(v.a, out)
			append(out, Access{.Read, v.place, s.span, false})
		case .Ref:            append(out, Access{.Borrow_Mut if v.mut else .Borrow, v.place, s.span, false})
		case .Address:        append(out, Access{.Raw, v.place, s.span, false})
		case .Len, .Cap, .Tag: append(out, Access{.Read, v.place, s.span, false})
		case .Aggregate:      for o in v.ops { operand(o, out) }
		}
		append(out, Access{.Write, s.place, s.span, false})
	case .Call, .Builtin:
		if s.kind == .Call { operand(s.callee, out) }
		for o in s.args { operand(o, out) }
		if s.has_place { append(out, Access{.Write, s.place, s.span, false}) }
	case .Bounds_Check:
		operand(s.args[0], out)
		// An array's length is part of its type. Everywhere else it is stored next to the elements, and
		// checking it before lending an element is part of that borrow.
		if s.fixed { return }
		append(out, Access{.Borrow_Mut if s.lending else .Read, s.place, s.span, true})
	case .Drop: append(out, Access{.Drop, s.place, s.span, false})
	case .Dead: append(out, Access{.Dead, s.place, s.span, false})
	}
}

// Whether storage reached by `proj` belongs to something other than the place it starts from.
@(private)
is_indirect :: proc(t: ^Type, proj: []Proj) -> bool {
	t := t
	for p in proj {
		if p.kind == .Deref || p.kind == .Index && (t.kind == .Slice || t.kind == .Multi_Pointer || t.kind == .String) { return true }
		t = project_type(t, p)
	}
	return false
}

@(private)
root_type :: proc(body: ^Body, p: Place) -> ^Type { return body.locals[p.local].type if p.local != GLOBAL else p.global.type }

@(private)
analyze :: proc(sink: ^Sink, body: ^Body) {
	before := error_count((sink)^)
	reachable := reachable_blocks(body)
	for b, i in body.blocks {
		if reachable[i] && b.term.kind == .Missing_Return {
			d := error(sink, "E0308", b.term.span, "missing `return` at the end of the procedure", "this point can be reached")
			label(d, sink, body.inst.span, fmt.aprintf("must return `%s`", body.locals[RETURN].type.name))
		}
	}
	check_moves(sink, body)
	// Drops are placed by now, so the borrow checker sees every one of them. Without a valid
	// placement its findings would only repeat the ownership errors.
	if error_count((sink)^) == before { check_borrows(sink, body) }
}

// For messages: names as the user wrote them.
@(private)
describe :: proc(body: ^Body, p: Place) -> string {
	if p.local != GLOBAL && body.locals[p.local].name == "" { return "temporary value" }
	s := body.locals[p.local].name if p.local != GLOBAL else p.global.name
	t := root_type(body, p)
	for proj in p.proj {
		switch proj.kind {
		case .Deref:   if t.kind != .Ref { s = fmt.aprintf("%s^", s) }
		case .Field:   s = fmt.aprintf("%s.%s", s, t.fields[proj.index].name)
		case .Index, .Key, .Value: s = fmt.aprintf("%s[_]", s)
		case .Payload: s = fmt.aprintf("%s.(%s)", s, t.variants[proj.index].name)
		}
		t = project_type(t, proj)
	}
	return fmt.aprintf("`%s`", s)
}

@(private)
declared :: proc(body: ^Body, p: Place) -> Span {
	if p.local == GLOBAL { return p.global.span }
	return body.locals[p.local].span if body.locals[p.local].name != "" else {}
}
