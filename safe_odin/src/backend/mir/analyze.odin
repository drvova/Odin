package mir

import "std:fmt"
import "sema"

Access_Kind :: enum { Read, Move, Borrow, Borrow_Mut, Raw, Write, Drop, Dead }

Access :: struct {
	kind:  Access_Kind,
	place: Place,
	span:  Span,
	bound: bool, // looks at the length only, not at the elements
}

// Everything a statement does to places, in the order it happens.
accesses_of :: proc(body: Body, s: Stmt, inout out: [dynamic]Access) {
	operand :: proc(o: Operand, inout out: [dynamic]Access) {
		#partial switch o.kind {
		case .Copy: append(inout out, Access{.Read, o.place, o.span, false})
		case .Move: append(inout out, Access{.Move, o.place, o.span, false})
		}
	}
	clear(inout out)
	switch s.kind {
	case .Assign:
		v := s.value
		switch v.kind {
		case .Use, .Unary, .Cast, .Transmute, .Wrap: operand(v.a, inout out)
		case .Binary: operand(v.a, inout out); operand(v.b, inout out)
		case .Slice:
			if v.has_a { operand(v.a, inout out) }
			if v.has_b { operand(v.b, inout out) }
			append(inout out, Access{.Borrow_Mut if v.mut else .Borrow, v.place, s.span, false})
		case .Lookup:
			operand(v.a, inout out)
			append(inout out, Access{.Borrow_Mut if v.mut else .Borrow, v.place, s.span, false})
		case .Next:
			operand(v.a, inout out)
			append(inout out, Access{.Read, v.place, s.span, false})
		case .Ref:             append(inout out, Access{.Borrow_Mut if v.mut else .Borrow, v.place, s.span, false})
		case .Address:         append(inout out, Access{.Raw, v.place, s.span, false})
		case .Len, .Cap, .Tag: append(inout out, Access{.Read, v.place, s.span, false})
		case .Aggregate:       for i in 0..<int(v.ops.count) { operand(operand_at(body, v.ops, i), inout out) }
		}
		append(inout out, Access{.Write, s.place, s.span, false})
	case .Call, .Builtin:
		if s.kind == .Call { operand(s.callee, inout out) }
		for i in 0..<int(s.args.count) { operand(operand_at(body, s.args, i), inout out) }
		if s.has_place { append(inout out, Access{.Write, s.place, s.span, false}) }
	case .Bounds_Check:
		operand(operand_at(body, s.args, 0), inout out)
		// An array's length is part of its type. Everywhere else it is stored next to the elements, and
		// checking it before lending an element is part of that borrow.
		if s.fixed { return }
		append(inout out, Access{.Borrow_Mut if s.lending else .Read, s.place, s.span, true})
	case .Drop: append(inout out, Access{.Drop, s.place, s.span, false})
	case .Dead: append(inout out, Access{.Dead, s.place, s.span, false})
	case .Leave: // nothing but the ends of locals, which whoever cares about them goes through one by one
	}
}

// Whether the storage of `p` belongs to something other than the local or global it starts from.
@(private)
is_indirect :: proc(c: Checker, body: Body, p: Place) -> bool { return leads_away(c, body, root_type(c, body, p), p.proj) }

// Whether the path `proj` leaves the storage of the `start` it begins in.
@(private)
leads_away :: proc(c: Checker, body: Body, start: Type_Id, proj: List) -> bool {
	t := start
	for i in 0..<int(proj.count) {
		p := body.projs[int(proj.first)+i]
		if p.kind == .Deref { return true }
		if p.kind == .Index {
			#partial switch kind_of(c, t) {
			case .Slice, .Multi_Pointer, .String: return true
			}
		}
		t = project_type(c, t, p)
	}
	return false
}

@(private)
root_type :: proc(c: Checker, body: Body, p: Place) -> Type_Id { return body.locals[p.local].type if p.local != GLOBAL else c.entities[p.global].type }

// Returns false, whatever was found, if deferred code would have to be repeated too often.
@(private)
analyze :: proc(c: Checker, inout found: Sink, inout body: Body) -> bool {
	if body.copies > MAX_COPIES { return false }
	reachable := reachable_blocks(body)
	for i in 0..<len(body.blocks) {
		if reachable[i] && body.blocks[i].term.kind == .Missing_Return {
			d := error(inout found, "E0308", body.blocks[i].term.span, "missing `return` at the end of the procedure", "this point can be reached")
			label(d, inout found, c.insts[body.inst].span, fmt.aprintf("must return `%s`", type_name(c, body.locals[RETURN].type)))
		}
	}
	if !check_moves(c, inout found, inout body) { return false }
	// Drops are placed by now, so the borrow checker sees every one of them. Without a valid
	// placement its findings would only repeat the ownership errors.
	if !has_news(c, found) { check_borrows(c, inout found, body) }
	return true
}

// Whether `found` has an error that was not reported before, for another instance of the same
// generic body. The keys are those of `diag.error`.
@(private)
has_news :: proc(c: Checker, found: Sink) -> bool {
	for d in found.items {
		at := d.labels[0].span
		key := fmt.aprintf("%s|%s|%d|%s", d.code, at.file, at.start, d.message)
		if key not_in c.sink.seen { return true }
	}
	return false
}

// For messages: names as the user wrote them.
@(private)
describe :: proc(c: Checker, body: Body, p: Place) -> String {
	if p.local != GLOBAL && body.locals[p.local].name == "" { return "temporary value" }
	s := fmt.aprint(body.locals[p.local].name if p.local != GLOBAL else c.entities[p.global].name)
	t := root_type(c, body, p)
	for i in 0..<int(p.proj.count) {
		proj := proj_at(body, p, i)
		switch proj.kind {
		case .Deref: if kind_of(c, t) != .Ref { s = fmt.aprintf("%s^", s) }
		case .Field: s = fmt.aprintf("%s.%s", s, sema.field_of(c.types, t, proj.index).name)
		case .Index, .Key, .Value: s = fmt.aprintf("%s[_]", s)
		case .Payload:             s = fmt.aprintf("%s.(%s)", s, type_name(c, sema.variant_of(c.types, t, proj.index)))
		}
		t = project_type(c, t, proj)
	}
	return fmt.aprintf("`%s`", s)
}

@(private)
declared :: proc(c: Checker, body: Body, p: Place) -> Span {
	if p.local == GLOBAL { return c.entities[p.global].span }
	return body.locals[p.local].span if body.locals[p.local].name != "" else Span{}
}
