package sema

import "std:fmt"
import "std:strings"
import "tree"

@(private)
check_body :: proc(inout c: Checker, inst: Inst_Id) {
	c.insts[inst].checked = true
	lit, type, span := c.insts[inst].lit, c.insts[inst].type, c.insts[inst].span
	if lit.body == 0 {
		error(inout c.sink, "E0308", span, fmt.aprintf("procedure `%s` has no body", c.insts[inst].name), "only foreign procedures may omit it")
		return
	}
	saved := c.ctx
	outer := c.insts[inst].outer
	c.ctx = outer
	if c.insts[inst].env.count > 0 { c.ctx.env = c.insts[inst].env }
	c.ctx.inst, c.ctx.owner = inst, ""
	c.ctx.unsafe, c.ctx.loops, c.ctx.in_defer, c.ctx.foreign_sig = 0, len(c.loops), false, false
	scope := add_scope(inout c, Scope{parent = outer.scope, boundary = true})
	c.ctx.scope = scope
	sig := signature(c, lit)
	if sig.convention != "" { err(inout c, lit.type, "E0658", fmt.aprintf("calling convention %s: not supported by Safe Odin yet", sig.convention), "") }
	params: [dynamic]Local_Id
	names := slots_of(c, sig)
	for s in names {
		if s.binds != "" { continue }
		p := param_of(c.types, type, len(params))
		l := Local{name = s.name, type = p.type, span = p.span, mode = p.mode, why_not = "`in` parameters are read-only"}
		// Interned procedure types may carry another declaration's spans.
		if at, ok := param_span(c, sig, len(params)); ok { l.span = at }
		switch p.mode {
		case .None, .In: l.ref = .None if is_scalar(c, p.type) else .Shared
		case .Inout:     l.ref = .Mut
		case .Sink:      l.mutable = true
		}
		id := add_local(inout c, l)
		append(inout params, id)
		bind(inout c, id)
	}
	kept := keep_variables(inout c, params[:])
	c.insts[inst].params = kept
	if sig.results.count > 0 {
		results: [dynamic]Local_Id
		index := 0
		named := false
		for i in 0..<int(sig.results.count) {
			f := field_node(c, sig.results, i)
			for j in 0..<int(f.names.count) { named ||= !is_blank(c, node(c, f.names, j)) }
		}
		result := c.types.all[type].result
		for i in 0..<int(sig.results.count) {
			f := field_node(c, sig.results, i)
			for j in 0..<int(f.names.count) {
				at := node(c, f.names, j)
				if name := name_of(c, at); name != "" && named {
					t := field_of(c.types, result, index).type if kind_of(c, result) == .Tuple else result
					id := add_local(inout c, Local{name = name, type = t, span = span_of(c, at), mutable = true})
					append(inout results, id)
					bind(inout c, id)
				}
				index += 1
			}
		}
		if len(results) == index {
			kept_results := keep_variables(inout c, results[:])
			c.insts[inst].results = kept_results
		}
	}
	c.insts[inst].end = closing(c, lit.body)
	body := check_block(inout c, lit.body)
	c.insts[inst].body = body
	c.ctx = saved
}

@(private="file")
keep_variables :: proc(inout c: Checker, list: []Local_Id) -> List {
	first := u32(len(c.variables))
	for x in list { append(inout c.variables, x) }
	return List{first, u32(len(list))}
}

@(private="file")
field_node :: proc(c: Checker, l: List, i: int) -> tree.Field {
	f, ok := data(c, node(c, l, i)).(tree.Field)
	assert(ok, "a signature is made of fields")
	return f
}

@(private="file")
param_span :: proc(c: Checker, sig: tree.Proc_Type, index: int) -> (Span, bool) {
	i := 0
	for k in 0..<int(sig.params.count) {
		f := field_node(c, sig.params, k)
		if poly_name_only(c, f) { continue }
		for j in 0..<int(f.names.count) {
			if i == index { return span_of(c, node(c, f.names, j)), true }
			i += 1
		}
	}
	return Span{}, false
}

@(private)
bind :: proc(inout c: Checker, l: Local_Id) {
	local := c.locals[l]
	if local.name == "_" || local.name == "" { return }
	declared_twice(inout c, local.name, local.span)
	e := add_entity(inout c, Entity{kind = .Local, name = local.name, type = local.type, span = local.span, local = l, state = .Resolved})
	c.scopes[c.ctx.scope].names[local.name] = e
}

// Complains if the innermost scope has the name already.
@(private="file")
declared_twice :: proc(inout c: Checker, name: string, span: Span) {
	old, dup := c.scopes[c.ctx.scope].names[name]
	if !dup { return }
	first := c.entities[old].span
	label(error(inout c.sink, "E0428", span, fmt.aprintf("the name `%s` is declared twice", name), "declared again here"), inout c.sink, first, "first declared here")
}

@(private)
push_scope :: proc(inout c: Checker) -> Scope_Id {
	old := c.ctx.scope
	inner := add_scope(inout c, Scope{parent = old})
	c.ctx.scope = inner
	return old
}

@(private="file")
push_loop :: proc(inout c: Checker, name: Node_Id, stmt: Node_Id, kind: Stmt_Kind, is_loop: bool) {
	l := Loop{name_of(c, name), stmt, kind, is_loop}
	append(inout c.loops, l)
}

@(private="file")
closing :: proc(c: Checker, n: Node_Id) -> Span {
	s := span_of(c, n)
	if block, ok := data(c, n).(tree.Block_Stmt); ok && !block.uses_do {
		return Span{s.file, block.close, block.close+1}
	}
	return Span{s.file, max(s.start, s.end-1), s.end}
}

@(private="file")
check_block :: proc(inout c: Checker, n: Node_Id) -> List {
	if !enter(inout c, n) { return List{} }
	defer leave(inout c)
	old := push_scope(inout c)
	defer c.ctx.scope = old
	if block, ok := data(c, n).(tree.Block_Stmt); ok { return check_stmts(inout c, block.stmts) }
	return check_single(inout c, n)
}

@(private="file")
check_stmts :: proc(inout c: Checker, list: List) -> List {
	out: [dynamic]Stmt
	for i in 0..<int(list.count) { check_stmt(inout c, node(c, list, i), inout out) }
	return keep_stmts(inout c, out[:])
}

@(private="file")
check_single :: proc(inout c: Checker, n: Node_Id) -> List {
	out: [dynamic]Stmt
	check_stmt(inout c, n, inout out)
	return keep_stmts(inout c, out[:])
}

@(private="file")
is_unsafe_block :: proc(c: Checker, block: tree.Block_Stmt) -> bool { return block.open in c.tree.files[c.ctx.file].annotations.unsafe_blocks }

@(private="file")
check_stmt :: proc(inout c: Checker, n: Node_Id, inout out: [dynamic]Stmt) {
	span := span_of(c, n)
	#partial switch x in data(c, n) {
	case tree.Empty_Stmt:
	case tree.Bad_Expr: err(inout c, n, "E0001", "expected a statement", "incomplete")
	case tree.Expr_Stmt:
		e := check_expr(inout c, x.expr)
		if e.kind == .Invalid { return }
		if e.kind != .Call && e.kind != .Builtin && !(e.kind == .Or_Return && (e.type == T_VOID || called(c, e))) {
			if e.kind == .Or_Return {
				d := err(inout c, n, "E0308", "the value of this expression is not used", "`or_return` leaves a value here")
				help(d, inout c.sink, "assign it to `_`")
				return
			}
			err(inout c, n, "E0308", "this expression has no effect", "its value is not used")
			return
		}
		append(inout out, Stmt{kind = .Expr, span = span, x = keep(inout c, e)})
	case tree.Value_Decl:  check_local_decl(inout c, n, x, inout out)
	case tree.Assign_Stmt: check_assign(inout c, n, x, inout out)
	case tree.Block_Stmt:
		s := Stmt{node = n, kind = .Block, span = span, end = closing(c, n)}
		is_unsafe := is_unsafe_block(c, x)
		if is_unsafe { c.ctx.unsafe += 1 }
		// Only a labelled block can be left with `break`.
		push_loop(inout c, x.label, n if x.label != 0 else 0, s.kind, false)
		s.body = check_block(inout c, n)
		pop(inout c.loops)
		if is_unsafe { c.ctx.unsafe -= 1 }
		append(inout out, s)
	case tree.If_Stmt:
		old := push_scope(inout c)
		s := Stmt{node = n, kind = .If, span = span, end = closing(c, x.body)}
		push_loop(inout c, x.label, n if x.label != 0 else 0, s.kind, false)
		if x.init != 0 { s.init = check_single(inout c, x.init) }
		cond := check_condition(inout c, x.cond)
		s.x = keep(inout c, cond)
		s.body = check_block(inout c, x.body)
		if x.else_stmt != 0 { s.els = check_block(inout c, x.else_stmt) }
		append(inout out, s)
		pop(inout c.loops)
		c.ctx.scope = old
	case tree.When_Stmt:
		if taken := when_branch(inout c, x); taken != 0 {
			if block, ok := data(c, taken).(tree.Block_Stmt); ok {
				for i in 0..<int(block.stmts.count) { check_stmt(inout c, node(c, block.stmts, i), inout out) }
			} else { check_stmt(inout c, taken, inout out) }
		}
	case tree.For_Stmt:
		old := push_scope(inout c)
		s := Stmt{node = n, kind = .For, span = span, end = closing(c, x.body)}
		if x.init != 0 { s.init = check_single(inout c, x.init) }
		if x.cond != 0 {
			cond := check_condition(inout c, x.cond)
			s.x = keep(inout c, cond)
		}
		if x.post != 0 { s.post = check_single(inout c, x.post) }
		push_loop(inout c, x.label, n, s.kind, true)
		s.body = check_block(inout c, x.body)
		pop(inout c.loops)
		append(inout out, s)
		c.ctx.scope = old
	case tree.Range_Stmt:       check_range(inout c, n, x, inout out)
	case tree.Switch_Stmt:      check_switch(inout c, n, x, inout out)
	case tree.Type_Switch_Stmt: check_type_switch(inout c, n, x, inout out)
	case tree.Return_Stmt:      check_return(inout c, n, x, inout out)
	case tree.Branch_Stmt:
		s := Stmt{kind = .Break if x.is_break else .Continue, span = span}
		if c.ctx.in_defer && len(c.loops) == c.ctx.loops {
			err(inout c, n, "E0308", "cannot leave a `defer` statement", "")
			return
		}
		want := name_of(c, x.label)
		for i := len(c.loops) - 1; i >= c.ctx.loops; i -= 1 {
			l := c.loops[i]
			if l.stmt == 0 || want != "" && l.label != want { continue }
			if s.kind == .Continue && !l.is_loop || want == "" && (l.kind == .Block || l.kind == .If) { continue }
			s.target = l.stmt
			break
		}
		if s.target == 0 {
			verb := "break" if x.is_break else "continue"
			message := fmt.aprintf("no enclosing loop labelled `%s` to `%s`", want, verb) if want != "" else fmt.aprintf("no enclosing loop to `%s`", verb)
			err(inout c, n, "E0268", sink message, "outside of a loop")
			return
		}
		append(inout out, s)
	case tree.Defer_Stmt:
		saved, loops := c.ctx.in_defer, c.ctx.loops
		c.ctx.in_defer, c.ctx.loops = true, len(c.loops)
		s := Stmt{kind = .Defer, span = span, end = span}
		is_unsafe := false
		if block, ok := data(c, x.stmt).(tree.Block_Stmt); ok { is_unsafe = is_unsafe_block(c, block) }
		if is_unsafe { c.ctx.unsafe += 1 }
		s.body = check_block(inout c, x.stmt)
		if is_unsafe { c.ctx.unsafe -= 1 }
		c.ctx.in_defer, c.ctx.loops = saved, loops
		append(inout out, s)
	case tree.Unsupported: unsupported(inout c, n, String(x.what))
	case tree.Import_Decl, tree.Foreign_Import_Decl, tree.Foreign_Block_Decl: err(inout c, n, "E0308", "only allowed at package level", "")
	case: unsupported(inout c, n, "this statement")
	}
}

// The variable that `n` names, or zero.
@(private="file")
new_local :: proc(inout c: Checker, n: Node_Id, t: Type_Id) -> Local_Id {
	name := name_of(c, n)
	if name == "" {
		err(inout c, n, "E0308", "expected a name", "")
		return 0
	}
	l := Local{name = name, type = t, span = span_of(c, n), mutable = true}
	return add_local(inout c, l)
}

@(private="file")
let :: proc(inout c: Checker, inout out: [dynamic]Stmt, l: Local_Id, value: Expr, span: Span) {
	append(inout out, Stmt{kind = .Let, span = span, local = l, x = keep(inout c, value)})
}

@(private="file")
check_local_decl :: proc(inout c: Checker, n: Node_Id, d: tree.Value_Decl, inout out: [dynamic]Stmt) {
	span := span_of(c, n)
	names, given := int(d.names.count), int(d.values.count)
	if d.attributes.count > 0 { unsupported(inout c, n, "attributes on local declarations") }
	if !d.is_mutable {
		for i in 0..<names {
			at := node(c, d.names, i)
			name := name_of(c, at)
			if name == "" || i >= given { continue }
			declared := Entity{name = name, span = span_of(c, at), pkg = c.ctx.pkg, expr = node(c, d.values, i), type_expr = d.type, ctx = c.ctx}
			declared.cname = strings.leak(local_cname(c, fmt.aprintf("%s_at%d", name, declared.span.start)))
			declared.ctx.loops = len(c.loops)
			e := add_entity(inout c, declared)
			classify(inout c, e)
			declared_twice(inout c, name, declared.span)
			c.scopes[c.ctx.scope].names[name] = e
			resolve(inout c, e)
			if c.entities[e].kind == .Proc && !c.entities[e].generic && c.entities[e].inst != 0 {
				inst := c.entities[e].inst
				if !c.insts[inst].checked { use_inst(inout c, inst) }
				check_defaults(inout c, e)
			}
		}
		return
	}
	t := resolve_type(inout c, d.type) if d.type != 0 else 0
	if given == 0 {
		for i in 0..<names {
			if l := new_local(inout c, node(c, d.names, i), t); l != 0 {
				let(inout c, inout out, l, Expr{kind = .Zero, type = t, span = c.locals[l].span}, span)
				bind(inout c, l)
			}
		}
		return
	}
	values: [dynamic]Expr
	if given == 1 && names > 1 {
		if !unpack(inout c, node(c, d.values, 0), names, inout values, inout out, span) {
			// Bind the names anyway: one mistake should not cascade into undeclared names.
			for _ in 0..<names { append(inout values, bad(c, n)) }
		}
	} else if given != names {
		err(inout c, n, "E0308", fmt.aprintf("%d names, but %d values", names, given), "")
		return
	} else {
		for i in 0..<given { append(inout values, check_expr(inout c, node(c, d.values, i), t)) }
	}
	locals: [dynamic]Local_Id
	for i in 0..<names {
		v := convert(inout c, values[i], t if t != 0 else default_type(c, values[i].type))
		if v.kind != .Invalid && (kind_of(c, v.type) == .Void || kind_of(c, v.type) == .Tuple) {
			err(inout c, n, "E0308", fmt.aprintf("cannot store `%s` in one variable", type_name(c, v.type)), "`or_return` took the only value" if v.kind == .Or_Return && v.type == T_VOID else "expected a single value")
			v = bad(c, n)
		}
		l := new_local(inout c, node(c, d.names, i), v.type)
		if l == 0 { continue }
		let(inout c, inout out, l, v, span)
		append(inout locals, l)
	}
	for l in locals { bind(inout c, l) }
}

// Spreads a multi-valued expression over `count` targets through a hidden tuple variable.
@(private="file")
unpack :: proc(inout c: Checker, n: Node_Id, count: int, inout values: [dynamic]Expr, inout out: [dynamic]Stmt, span: Span) -> bool {
	inner := unparen(c, n)
	_, is_assertion := data(c, inner).(tree.Type_Assertion)
	_, is_index := data(c, inner).(tree.Index_Expr)
	e := check_pair(inout c, n) if is_assertion && count == 2 else check_expr(inout c, n)
	if e.kind == .Invalid { return false }
	if is_index && count == 2 && e.kind == .Index && kind_of(c, c.exprs[e.a].type) == .Map {
		if needs_drop(c, e.type) { owned_in_map(inout c, n, e.type); return false }
		pair := tuple_of(inout c, {e.type, T_BOOL})
		e = Expr{kind = .Lookup, type = pair, span = e.span, a = e.a, b = e.b}
	}
	have := int(c.types.all[e.type].fields.count) if kind_of(c, e.type) == .Tuple else 1
	if kind_of(c, e.type) != .Tuple || have != count {
		err(inout c, n, "E0308", fmt.aprintf("expected %d values, found %d", count, have), "")
		return false
	}
	l := add_local(inout c, Local{name = "", type = e.type, span = e.span, mutable = true})
	let(inout c, inout out, l, e, span)
	for i in 0..<count {
		base := keep(inout c, Expr{kind = .Local, type = e.type, span = e.span, local = l})
		append(inout values, Expr{kind = .Field, type = field_of(c.types, e.type, i).type, span = e.span, a = base, index = i})
	}
	return true
}

@(private="file")
is_blank :: proc(c: Checker, n: Node_Id) -> bool { return name_of(c, n) == "_" }

// What `n` stands for as the target of an assignment. There is none for `_`.
@(private="file")
check_target :: proc(inout c: Checker, n: Node_Id) -> (e: Expr, some: bool) {
	if is_blank(c, n) { return Expr{}, false }
	a := check_expr(inout c, n)
	if a.kind == .Invalid { return a, true }
	if a.kind == .Index && kind_of(c, c.exprs[a.a].type) == .Map && c.types.all[c.exprs[a.a].type].key == T_OWNED {
		// The map keeps this key, so it has to own it.
		x, ok := data(c, unparen(c, n)).(tree.Index_Expr)
		assert(ok, "an element is not written as one")
		given := check_expr(inout c, x.index, T_OWNED)
		key := convert(inout c, given, T_OWNED)
		if key.kind == .Invalid { return key, true }
		a.b = keep(inout c, key)
	}
	if !require_mutable(inout c, n, a, "E0594", "assign to") { return bad(c, n), true }
	if is_exclusive_slice(c, a) {
		help(err(inout c, n, "E0594", fmt.aprintf("cannot rebind the `inout` slice `%s`", describe(c, a)), "would redirect an exclusive borrow"), inout c.sink, "assign to its elements, or take a new slice in a local variable")
		return bad(c, n), true
	}
	return a, true
}

@(private="file")
check_assign :: proc(inout c: Checker, n: Node_Id, x: tree.Assign_Stmt, inout out: [dynamic]Stmt) {
	span := span_of(c, n)
	left, right := int(x.lhs.count), int(x.rhs.count)
	if x.op != .None {
		if left != 1 || right != 1 { err(inout c, n, "E0308", "compound assignment takes one target and one value", ""); return }
		a, some := check_target(inout c, node(c, x.lhs, 0))
		if !some { err(inout c, node(c, x.lhs, 0), "E0308", "`_` has no value to update", ""); return }
		b := check_expr(inout c, node(c, x.rhs, 0), a.type if a.kind != .Invalid else 0)
		e := binary(inout c, n, x.op, a, b)
		if e.kind == .Invalid { return }
		append(inout out, Stmt{kind = .Op_Assign, span = span, x = keep(inout c, a), y = e.b, op = x.op})
		return
	}
	lhs: [dynamic]Expr_Id // zero for `_`
	for i in 0..<left {
		a, some := check_target(inout c, node(c, x.lhs, i))
		append(inout lhs, keep(inout c, a) if some else 0)
	}
	values: [dynamic]Expr
	first: [dynamic]Stmt
	if right == 1 && left > 1 {
		if !unpack(inout c, node(c, x.rhs, 0), left, inout values, inout first, span) { return }
	} else if right != left {
		err(inout c, n, "E0308", fmt.aprintf("%d targets, but %d values", left, right), "")
		return
	} else {
		for i in 0..<right { append(inout values, check_expr(inout c, node(c, x.rhs, i), c.exprs[lhs[i]].type if lhs[i] != 0 && c.exprs[lhs[i]].kind != .Invalid else 0)) }
	}
	rhs: [dynamic]Expr_Id
	for i in 0..<len(values) {
		v := convert(inout c, values[i], c.exprs[lhs[i]].type if lhs[i] != 0 else default_type(c, values[i].type))
		if v.kind == .Invalid { return }
		append(inout rhs, keep(inout c, v))
	}
	append(inout out, Stmt{kind = .Assign, span = span, lhs = keep_links(inout c, lhs[:]), rhs = keep_links(inout c, rhs[:]), init = keep_stmts(inout c, first[:])})
}

@(private="file")
Range :: struct {
	lo, hi:    Expr,
	inclusive: bool,
}

@(private="file")
range_bounds :: proc(inout c: Checker, n: Node_Id, hint: Type_Id) -> (bounds: Range, ok: bool) {
	b, is_binary := data(c, unparen(c, n)).(tree.Binary_Expr)
	if !is_binary || b.op != .Range_Half && b.op != .Range_Full { return Range{}, false }
	lo := check_expr(inout c, b.left, hint)
	hi := check_expr(inout c, b.right, lo.type if lo.kind != .Invalid && !is_untyped(lo.type) else hint)
	t := unify_operands(inout c, n, inout lo, inout hi)
	if is_untyped(t) {
		t = hint if hint != 0 else default_type(c, t)
		lo = convert(inout c, lo, t)
		hi = convert(inout c, hi, t)
	}
	return Range{lo, hi, b.op == .Range_Full}, true
}

@(private="file")
loop_name :: proc(c: Checker, vals: List, i: int) -> (n: Node_Id, mode: Mode) {
	if i >= int(vals.count) { return 0, .None }
	v := node(c, vals, i)
	if a, ok := mode_at(c, v); ok { return v, a.mode }
	if u, ok := data(c, v).(tree.Unary_Expr); ok && u.op == .And { return u.expr, .Inout }
	return v, .None
}

// The variable of a loop: `name`, or a hidden one if there is no name.
@(private="file")
loop_local :: proc(inout c: Checker, name: Node_Id, t: Type_Id, span: Span) -> Local_Id {
	return new_local(inout c, name, t) if name != 0 else add_local(inout c, Local{name = "", type = t, span = span})
}

@(private="file")
make_fixed :: proc(inout c: Checker, l: Local_Id) {
	if l != 0 { c.locals[l].mutable, c.locals[l].why_not = false, "loop variables are read-only" }
}

@(private="file")
check_range :: proc(inout c: Checker, n: Node_Id, x: tree.Range_Stmt, inout out: [dynamic]Stmt) {
	span := span_of(c, n)
	old := push_scope(inout c)
	defer c.ctx.scope = old
	s := Stmt{node = n, kind = .For_Range, span = span, end = closing(c, x.body)}
	if x.init != 0 { s.init = check_single(inout c, x.init) }
	name, mode := loop_name(c, x.vals, 0)
	index_name, index_mode := loop_name(c, x.vals, 1)
	if x.vals.count > 2 || index_mode != .None && index_mode != .Inout { err(inout c, n, "E0308", "a loop binds an element and an index", ""); return }

	if range, ok := range_bounds(inout c, x.expr, 0); ok {
		if index_mode != .None { err(inout c, n, "E0308", "a loop binds an element and an index", ""); return }
		s.x = keep(inout c, range.lo)
		s.y = keep(inout c, range.hi)
		s.inclusive = range.inclusive
		t := range.lo.type
		if range.lo.kind != .Invalid && range.hi.kind != .Invalid && kind_of(c, t) != .Int && kind_of(c, t) != .Rune {
			err(inout c, x.expr, "E0308", fmt.aprintf("cannot iterate over a range of `%s`", type_name(c, t)), "expected integers")
			t = T_INVALID
		}
		s.local = loop_local(inout c, name, t, span)
		if index_name != 0 { s.index = new_local(inout c, index_name, T_INT) }
	} else {
		s.kind = .For_Each
		over := check_expr(inout c, x.expr)
		s.x = keep(inout c, over)
		t := over.type
		if kind_of(c, t) == .Map {
			key, elem := c.types.all[t].key, c.types.all[t].elem
			s.kind = .For_Map
			if mode == .Inout { help(err(inout c, n, "E0308", "the keys of a map cannot be changed", ""), inout c.sink, "write `for k, inout v in m`"); return }
			if index_mode == .Inout && !require_mutable(inout c, x.expr, over, "E0596", "borrow as `inout`") { return }
			s.local = loop_local(inout c, name, key, span)
			if s.local == 0 { return }
			if !is_scalar(c, key) { c.locals[s.local].ref = .Shared }
			make_fixed(inout c, s.local)
			bind(inout c, s.local)
			if index_name != 0 {
				s.index = new_local(inout c, index_name, elem)
				if s.index == 0 { return }
				if index_mode == .Inout { c.locals[s.index].ref = .Mut } else {
					if !is_scalar(c, elem) { c.locals[s.index].ref = .Shared }
					make_fixed(inout c, s.index)
				}
				bind(inout c, s.index)
			}
			push_loop(inout c, x.label, n, s.kind, true)
			s.body = check_block(inout c, x.body)
			pop(inout c.loops)
			append(inout out, s)
			return
		}
		if index_mode != .None && kind_of(c, t) != .Invalid { err(inout c, n, "E0308", "a loop binds an element and an index", ""); return }
		if c.types.all[t].text { t = T_STRING }
		#partial switch kind_of(c, t) {
		case .Array, .Slice, .Dynamic: t = c.types.all[t].elem
		case .Invalid:
		case:
			if kind_of(c, t) == .String { unsupported(inout c, x.expr, "iterating over the runes of a string") } else { err(inout c, x.expr, "E0308", fmt.aprintf("cannot iterate over `%s`", type_name(c, t)), "expected an array, a slice or a range") }
			t = T_INVALID
		}
		s.local = loop_local(inout c, name, t, span)
		if s.local != 0 {
			if mode == .Inout {
				is_slice := kind_of(c, over.type) == .Slice
				writable := is_exclusive_slice(c, over) if is_slice else require_mutable(inout c, x.expr, over, "E0596", "borrow as `inout`")
				if is_slice && !writable { err(inout c, x.expr, "E0596", "cannot iterate over a shared slice by `inout`", "a slice is a shared borrow of its elements") }
				c.locals[s.local].ref = .Mut
			} else if kind_of(c, t) != .Invalid && !is_scalar(c, t) {
				c.locals[s.local].ref = .Shared
			}
		}
		if index_name != 0 { s.index = new_local(inout c, index_name, T_INT) }
	}
	if s.local == 0 { return }
	if c.locals[s.local].ref != .Mut { make_fixed(inout c, s.local) }
	make_fixed(inout c, s.index)
	bind(inout c, s.local)
	if s.index != 0 { bind(inout c, s.index) }
	push_loop(inout c, x.label, n, s.kind, true)
	s.body = check_block(inout c, x.body)
	pop(inout c.loops)
	append(inout out, s)
}

// The statements in the body of a switch, which are its cases.
@(private="file")
clauses_of :: proc(c: Checker, body: Node_Id) -> List {
	block, ok := data(c, body).(tree.Block_Stmt)
	assert(ok, "the body of a switch is a block")
	return block.stmts
}

@(private="file")
keep_cases :: proc(inout c: Checker, list: []Case) -> List {
	first := u32(len(c.cases))
	for x in list { append(inout c.cases, x) }
	return List{first, u32(len(list))}
}

@(private="file")
check_switch :: proc(inout c: Checker, n: Node_Id, x: tree.Switch_Stmt, inout out: [dynamic]Stmt) {
	old := push_scope(inout c)
	defer c.ctx.scope = old
	s := Stmt{node = n, kind = .Switch, span = span_of(c, n), end = closing(c, x.body)}
	if x.init != 0 { s.init = check_single(inout c, x.init) }
	given := check_expr(inout c, x.cond) if x.cond != 0 else Expr{kind = .Const_Bool, type = T_BOOL, flag = true, span = s.span}
	given = convert(inout c, given, default_type(c, given.type))
	given = view(inout c, given)
	s.x = keep(inout c, given)
	t := given.type
	kind := kind_of(c, t)
	if kind == .Union {
		help(err(inout c, x.cond, "E0308", fmt.aprintf("cannot compare the union `%s` against values", type_name(c, t)), "a tagged union"), inout c.sink, "switch on its variants with `switch v in x { case T: ... }`")
		return
	}
	#partial switch kind {
	case .Bool, .Int, .Float, .Rune, .String, .Enum, .Invalid:
	case: err(inout c, x.cond, "E0308", fmt.aprintf("cannot switch on `%s`", type_name(c, t)), "")
	}
	push_loop(inout c, x.label, n, s.kind, false)
	cases: [dynamic]Case
	covered: map[Wide]Span
	has_default := false
	valid := kind != .Invalid
	clauses := clauses_of(c, x.body)
	for i in 0..<int(clauses.count) {
		at := node(c, clauses, i)
		clause, ok := data(c, at).(tree.Case_Clause)
		if !ok { continue }
		k := Case{span = span_of(c, at), is_default = clause.list.count == 0}
		has_default ||= k.is_default
		values: [dynamic]Case_Value
		for j in 0..<int(clause.list.count) {
			v := node(c, clause.list, j)
			lo, hi: Expr
			inclusive := false
			range, is_range := range_bounds(inout c, v, t)
			if is_range {
				lo = convert(inout c, range.lo, t)
				hi = convert(inout c, range.hi, t)
				inclusive = range.inclusive
				valid &&= hi.kind != .Invalid
			} else {
				lo = check_expr(inout c, v, t)
				lo = convert(inout c, lo, t)
			}
			valid &&= lo.kind != .Invalid
			if is_range && kind == .Enum && lo.kind == .Const_Int && hi.kind == .Const_Int {
				for m in 0..<int(c.types.all[t].members.count) {
					value := member_of(c.types, t, m).value
					if w_cmp(value, lo.int_val) < 0 || w_cmp(value, hi.int_val) > 0 || w_cmp(value, hi.int_val) == 0 && !inclusive || value in covered { continue }
					covered[value] = lo.span
				}
			}
			if !is_range && lo.kind == .Const_Int {
				if first, dup := covered[lo.int_val]; dup { label(err(inout c, v, "E0428", "duplicate case", "already handled"), inout c.sink, first, "first handled here") } else { covered[lo.int_val] = lo.span }
			}
			cv := Case_Value{lo = keep(inout c, lo), inclusive = inclusive}
			if is_range { cv.hi = keep(inout c, hi) }
			append(inout values, cv)
		}
		k.values = List{u32(len(c.case_values)), u32(len(values))}
		for v in values { append(inout c.case_values, v) }
		inner := push_scope(inout c)
		k.body = check_stmts(inout c, clause.body)
		c.ctx.scope = inner
		append(inout cases, k)
	}
	s.cases = keep_cases(inout c, cases[:])
	if kind == .Enum && !has_default && !x.partial && valid {
		missing: strings.Builder
		for i in 0..<int(c.types.all[t].members.count) {
			m := member_of(c.types, t, i)
			if m.value not_in covered { fmt.sbprintf(inout missing, "%s`.%s`", ", " if len(strings.to_string(missing)) > 0 else "", m.name) }
		}
		report_missing(inout c, x.cond, "enum", t, strings.finish(sink missing))
		s.exhaustive = true
	}
	append(inout out, s)
	pop(inout c.loops)
}

// `missing` is the list of what is not covered; "" if nothing is missing.
@(private="file")
report_missing :: proc(inout c: Checker, n: Node_Id, what: string, t: Type_Id, sink missing: String) {
	if len(missing) == 0 { return }
	d := err(inout c, n, "E0004", fmt.aprintf("non-exhaustive switch on %s `%s`: %s not handled", what, type_name(c, t), missing), fmt.aprintf("not covered: %s", missing))
	if e := c.types.all[t].entity; e != 0 {
		span := c.entities[e].span
		label(d, inout c.sink, span, fmt.aprintf("%s declared here", what))
	}
	help(d, inout c.sink, "add the missing cases, a default `case:`, or mark the switch `#partial`")
}

@(private="file")
check_type_switch :: proc(inout c: Checker, n: Node_Id, x: tree.Type_Switch_Stmt, inout out: [dynamic]Stmt) {
	s := Stmt{node = n, kind = .Type_Switch, span = span_of(c, n), end = closing(c, x.body)}
	tag, ok := data(c, x.tag).(tree.Assign_Stmt)
	if !ok || tag.rhs.count != 1 { unsupported(inout c, n, "this form of type switch"); return }
	name, mode := loop_name(c, tag.lhs, 0)
	value := node(c, tag.rhs, 0)
	given := check_expr(inout c, value)
	s.x = keep(inout c, given)
	t := given.type
	if kind_of(c, t) == .Invalid { return }
	if kind_of(c, t) != .Union {
		err(inout c, value, "E0308", fmt.aprintf("cannot switch on the variants of `%s`", type_name(c, t)), "not a union")
		return
	}
	if mode == .Inout && !require_mutable(inout c, value, given, "E0596", "borrow as `inout`") { return }
	push_loop(inout c, x.label, n, s.kind, false)
	no_nil, count := c.types.all[t].no_nil, int(c.types.all[t].variants.count)
	cases: [dynamic]Case
	covered: map[int]Span
	has_default, valid := false, true
	clauses := clauses_of(c, x.body)
	for i in 0..<int(clauses.count) {
		at := node(c, clauses, i)
		clause, is_clause := data(c, at).(tree.Case_Clause)
		if !is_clause { continue }
		k := Case{span = span_of(c, at), is_default = clause.list.count == 0}
		has_default ||= k.is_default
		variants: [dynamic]int
		for j in 0..<int(clause.list.count) {
			v := node(c, clause.list, j)
			index := -2
			if name_of(c, v) == "nil" {
				index = -1
				if no_nil {
					err(inout c, v, "E0308", fmt.aprintf("`%s` is a `#no_nil` union", type_name(c, t)), "can never match")
					valid = false
					continue
				}
			} else {
				vt := resolve_type(inout c, v)
				if kind_of(c, vt) == .Invalid { valid = false; continue }
				for u in 0..<count { if variant_of(c.types, t, u) == vt { index = u } }
				if index == -2 {
					err(inout c, v, "E0308", fmt.aprintf("`%s` is not a variant of `%s`", type_name(c, vt), type_name(c, t)), "can never match")
					valid = false
					continue
				}
			}
			if first, dup := covered[index]; dup { label(err(inout c, v, "E0428", "duplicate case", "already handled"), inout c.sink, first, "first handled here") } else { covered[index] = span_of(c, v) }
			append(inout variants, index)
		}
		k.variants = List{u32(len(c.numbers)), u32(len(variants))}
		for v in variants { append(inout c.numbers, v) }
		inner := push_scope(inout c)
		if name != 0 && !is_blank(c, name) {
			// One variant binds its payload; several, or the default, bind the whole union.
			bt := variant_of(c.types, t, variants[0]) if len(variants) == 1 && variants[0] >= 0 else t
			if l := new_local(inout c, name, bt); l != 0 {
				c.locals[l].mutable, c.locals[l].why_not = false, "it is a read-only view of the union's value"
				if mode == .Inout { c.locals[l].ref = .Mut } else if !is_scalar(c, bt) { c.locals[l].ref = .Shared }
				k.binding = l
				bind(inout c, l)
			}
		}
		k.body = check_stmts(inout c, clause.body)
		c.ctx.scope = inner
		append(inout cases, k)
	}
	s.cases = keep_cases(inout c, cases[:])
	if !has_default && !x.partial && valid {
		missing: strings.Builder
		for i in 0..<count {
			if i not_in covered { fmt.sbprintf(inout missing, "%s`%s`", ", " if len(strings.to_string(missing)) > 0 else "", type_name(c, variant_of(c.types, t, i))) }
		}
		report_missing(inout c, value, "tagged union", t, strings.finish(sink missing))
	}
	s.exhaustive = !has_default && len(covered) == count+(0 if no_nil else 1)
	append(inout out, s)
	pop(inout c.loops)
}

@(private="file")
check_return :: proc(inout c: Checker, n: Node_Id, x: tree.Return_Stmt, inout out: [dynamic]Stmt) {
	if c.ctx.in_defer { err(inout c, n, "E0308", "cannot return from a `defer` statement", ""); return }
	s := Stmt{kind = .Return, span = span_of(c, n)}
	check_results(inout c, n, x.results, inout s)
	append(inout out, s)
}

// Fills in what a `return` returns; nothing if that is wrong.
@(private="file")
check_results :: proc(inout c: Checker, n: Node_Id, given: List, inout s: Stmt) {
	want := c.types.all[c.insts[c.ctx.inst].type].result
	kind := kind_of(c, want)
	list: [dynamic]Expr_Id
	if given.count == 0 {
		if kind == .Void { return }
		results := c.insts[c.ctx.inst].results
		if results.count == 0 {
			err(inout c, n, "E0308", fmt.aprintf("missing return value of type `%s`", type_name(c, want)), "returns nothing")
			return
		}
		for i in 0..<int(results.count) {
			l := c.variables[int(results.first)+i]
			append(inout list, keep(inout c, Expr{kind = .Local, type = c.locals[l].type, span = s.span, local = l}))
		}
		s.rhs = keep_links(inout c, list[:])
		return
	}
	count := 0 if kind == .Void else int(c.types.all[want].fields.count) if kind == .Tuple else 1
	if given.count == 1 && count > 1 {
		e := check_expr(inout c, node(c, given, 0))
		if e.kind == .Invalid { return }
		if e.type != want { mismatch(inout c, e, want); return }
		s.x = keep(inout c, e)
		return
	}
	if kind == .Invalid && given.count > 1 { // how many there should be is not known
		for i in 0..<int(given.count) { _ = check_expr(inout c, node(c, given, i), T_INVALID) }
		return
	}
	if int(given.count) != count {
		err(inout c, n, "E0308", fmt.aprintf("expected %d return value%s, found %d", count, "" if count == 1 else "s", int(given.count)), fmt.aprintf("procedure returns `%s`", type_name(c, want)))
		return
	}
	for i in 0..<count {
		t := field_of(c.types, want, i).type if kind == .Tuple else want
		e := check_expr(inout c, node(c, given, i), t)
		e = convert(inout c, e, t)
		append(inout list, keep(inout c, e))
	}
	s.rhs = keep_links(inout c, list[:])
}

// Whether what `e` tests, an `or_return`, comes from a call, which is worth a statement of its own.
@(private="file")
called :: proc(c: Checker, e: Expr) -> bool {
	at := e
	for at.kind == .Or_Return { at = c.exprs[at.a] }
	return at.kind == .Call || at.kind == .Builtin
}

// `x or_return`: what `x` yields without its last value. If that one is `false`, or an error that is not `nil`, the
// procedure returns it. The return is made of the statements that could have been written for it.
@(private)
check_or_return :: proc(inout c: Checker, n: Node_Id, x: tree.Or_Return_Expr) -> Expr {
	given := check_optional(inout c, x.expr)
	if given.kind == .Invalid { return given }
	span := span_of(c, n)
	if c.ctx.inst == 0 || c.ctx.defaulting != 0 {
		err(inout c, n, "E0308", "`or_return` can only be used within a procedure", "nothing to return from")
		return bad(c, n)
	}
	if c.ctx.in_defer {
		err(inout c, n, "E0308", "`or_return` cannot be used within a `defer` statement", "")
		return bad(c, n)
	}

	l := add_local(inout c, Local{name = "", type = given.type, span = given.span, mutable = true})
	whole := Expr{kind = .Local, type = given.type, span = given.span, local = l}
	parts: [dynamic]Expr
	if kind_of(c, given.type) == .Tuple {
		base := keep(inout c, whole)
		for i in 0..<int(c.types.all[given.type].fields.count) {
			append(inout parts, Expr{kind = .Field, type = field_of(c.types, given.type, i).type, span = given.span, a = base, index = i})
		}
	} else { append(inout parts, whole) }
	last := pop(inout parts)
	// A variable keeps its error unless that is returned.
	stays := is_variable(c, given)
	test, testable := succeeds(inout c, given if stays else last)
	if !testable {
		err(inout c, x.expr, "E0308", fmt.aprintf("`or_return` needs a last value that is a boolean or can be `nil`, found `%s`", type_name(c, last.type)), "neither `ok` nor an error")
		return bad(c, n)
	}
	if given.kind == .Lookup && needs_drop(c, parts[0].type) { return owned_in_map(inout c, x.expr, parts[0].type) }

	failed := return_early(inout c, n, last)
	if failed.count == 0 { return bad(c, n) }
	e := Expr{kind = .Or_Return, type = T_VOID, span = span, a = keep(inout c, given), b = keep(inout c, test), local = l, list = failed, flag = stays}
	if len(parts) == 1 {
		e.type = parts[0].type
		e.c = keep(inout c, parts[0])
	} else if len(parts) > 1 {
		types: [dynamic]Type_Id
		values: [dynamic]Expr_Id
		for p in parts {
			append(inout types, p.type)
			append(inout values, keep(inout c, p))
		}
		e.type = tuple_of(inout c, types[:])
		e.c = keep(inout c, Expr{kind = .Aggregate, type = e.type, span = span, list = keep_links(inout c, values[:])})
	}
	return e
}

// Whether `e` is a variable or a field of one.
@(private="file")
is_variable :: proc(c: Checker, e: Expr) -> bool {
	at := e
	for at.kind == .Field { at = c.exprs[at.a] }
	return at.kind == .Local
}

// Whether the last value `e` says that all went well.
@(private="file")
succeeds :: proc(inout c: Checker, e: Expr) -> (test: Expr, ok: bool) {
	none := Expr{kind = .Zero, type = e.type, span = e.span}
	#partial switch kind_of(c, e.type) {
	case .Bool: return e, true
	case .Enum: none.kind = .Const_Int // the member that is zero
	case:       if !has_nil(c, e.type) || c.types.all[e.type].text { return Expr{}, false }
	}
	x, y := keep(inout c, e), keep(inout c, none)
	return Expr{kind = .Binary, op = .Cmp_Eq, type = T_BOOL, span = e.span, a = x, b = y}, true
}

// The statements that return `e` as the last result, and the others as they are; none if that is wrong.
@(private="file")
return_early :: proc(inout c: Checker, n: Node_Id, e: Expr) -> List {
	want, results := c.types.all[c.insts[c.ctx.inst].type].result, c.insts[c.ctx.inst].results
	kind := kind_of(c, want)
	if kind == .Invalid { return List{} }
	if kind == .Void {
		err(inout c, n, "E0308", "`or_return` needs a procedure that returns something", "this one returns nothing")
		return List{}
	}
	if kind == .Tuple {
		if results.count == 0 {
			d := err(inout c, n, "E0308", "`or_return` in a procedure with several results needs names for them", fmt.aprintf("procedure returns `%s`", type_name(c, want)))
			help(d, inout c.sink, "name the results: those before the last are returned as they are")
			return List{}
		}
		want = field_of(c.types, want, int(c.types.all[want].fields.count)-1).type
	}
	span := span_of(c, n)
	value := e
	value.span.start = span.end - len("or_return")
	value.span.end = span.end
	before := len(c.sink.items)
	value = convert(inout c, value, want)
	if value.kind == .Invalid {
		if len(c.sink.items) > before { note(Diag_Id(len(c.sink.items)), inout c.sink, fmt.aprintf("`or_return` returns the last value here, a `%s`, as the last result of the procedure", type_name(c, e.type))) }
		return List{}
	}

	list: [dynamic]Stmt
	s := Stmt{kind = .Return, span = span}
	if results.count == 0 { s.rhs = keep_links(inout c, {keep(inout c, value)}) } else {
		r := c.variables[int(results.first)+int(results.count)-1]
		target := keep(inout c, Expr{kind = .Local, type = want, span = span, local = r})
		stored := keep(inout c, value)
		append(inout list, Stmt{kind = .Assign, span = span, lhs = keep_links(inout c, {target}), rhs = keep_links(inout c, {stored})})
		check_results(inout c, n, List{}, inout s)
	}
	append(inout list, s)
	return keep_stmts(inout c, list[:])
}
