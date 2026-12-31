package sema

import "core:fmt"
import "core:strings"
import "tree"

@(private)
check_body :: proc(c: ^Checker, inst: ^Proc_Inst) {
	inst.checked = true
	if inst.lit.body == 0 {
		error(c.sink, "E0308", inst.span, fmt.aprintf("procedure `%s` has no body", inst.name), "only foreign procedures may omit it")
		return
	}
	ctx := new_clone(inst.outer^)
	ctx.env = inst.env if inst.env != nil else inst.outer.env
	ctx.inst = inst
	ctx.unsafe, ctx.loops, ctx.in_defer, ctx.foreign_sig = 0, nil, false, false
	ctx.scope = new_clone(Scope{parent = inst.outer.scope, boundary = true})
	sig := signature(ctx, inst.lit)
	if sig.convention != "" { err(ctx, inst.lit.type, "E0658", fmt.aprintf("calling convention %s: not supported by Safe Odin yet", sig.convention), "") }
	params := make([]^Local, len(inst.type.params))
	names := slots_of(ctx, sig)
	next := 0
	for s in names {
		if s.binds != "" { continue }
		p := inst.type.params[next]
		l := new_clone(Local{name = s.name, type = p.type, span = p.span, mode = p.mode, why_not = "`in` parameters are read-only"})
		// Interned procedure types may carry another declaration's spans.
		if span, ok := param_span(ctx, sig, next); ok { l.span = span }
		switch p.mode {
		case .None, .In: l.ref = .None if is_scalar(p.type) else .Shared
		case .Inout:     l.ref = .Mut
		case .Sink:      l.mutable = true
		}
		params[next] = l
		next += 1
		bind(ctx, l)
	}
	inst.params = params
	if sig.results.count > 0 {
		results: [dynamic]^Local
		index := 0
		named := false
		for f in nodes(ctx, sig.results) { for name in nodes(ctx, data(ctx, f).(tree.Field).names) { named ||= !is_blank(ctx, name) } }
		for f in nodes(ctx, sig.results) {
			for at in nodes(ctx, data(ctx, f).(tree.Field).names) {
				if name := name_of(ctx, at); name != "" && named {
					t := inst.type.result.fields[index].type if inst.type.result.kind == .Tuple else inst.type.result
					l := new_clone(Local{name = name, type = t, span = span_of(ctx, at), mutable = true})
					append(&results, l)
					bind(ctx, l)
				}
				index += 1
			}
		}
		if len(results) == index { inst.results = results[:] }
	}
	inst.end = closing(ctx, inst.lit.body)
	inst.body = check_block(ctx, inst.lit.body)
}

@(private)
param_span :: proc(ctx: ^Ctx, sig: tree.Proc_Type, index: int) -> (Span, bool) {
	i := 0
	for id in nodes(ctx, sig.params) {
		f := data(ctx, id).(tree.Field)
		if poly_name_only(ctx, f) { continue }
		for n in nodes(ctx, f.names) {
			if i == index { return span_of(ctx, n), true }
			i += 1
		}
	}
	return {}, false
}

@(private)
bind :: proc(ctx: ^Ctx, l: ^Local) {
	if l.name == "_" || l.name == "" { return }
	if old, dup := ctx.scope.names[l.name]; dup {
		label(error(ctx.c.sink, "E0428", l.span, fmt.aprintf("the name `%s` is declared twice", l.name), "declared again here"), ctx.c.sink, old.span, "first declared here")
	}
	ctx.scope.names[l.name] = new_clone(Entity{kind = .Local, name = l.name, type = l.type, span = l.span, local = l, state = .Resolved})
}

@(private)
push_scope :: proc(ctx: ^Ctx) -> ^Scope {
	old := ctx.scope
	ctx.scope = new_clone(Scope{parent = old})
	return old
}

@(private)
closing :: proc(ctx: ^Ctx, n: Node_Id) -> Span {
	s := span_of(ctx, n)
	if block, ok := data(ctx, n).(tree.Block_Stmt); ok && !block.uses_do {
		return {s.file, block.close, block.close+1}
	}
	return {s.file, max(s.start, s.end-1), s.end}
}

@(private)
check_block :: proc(ctx: ^Ctx, n: Node_Id) -> []Stmt {
	if !enter(ctx, n) { return nil }
	defer leave(ctx)
	old := push_scope(ctx)
	defer ctx.scope = old
	if block, ok := data(ctx, n).(tree.Block_Stmt); ok { return check_stmts(ctx, nodes(ctx, block.stmts)) }
	return check_stmts(ctx, {n})
}

@(private)
check_stmts :: proc(ctx: ^Ctx, list: []Node_Id) -> []Stmt {
	out: [dynamic]Stmt
	for s in list { check_stmt(ctx, s, &out) }
	return out[:]
}

@(private)
check_stmt :: proc(ctx: ^Ctx, n: Node_Id, out: ^[dynamic]Stmt) {
	span := span_of(ctx, n)
	#partial switch x in data(ctx, n) {
	case tree.Empty_Stmt:
	case tree.Bad_Expr: err(ctx, n, "E0001", "expected a statement", "incomplete")
	case tree.Expr_Stmt:
		e := check_expr(ctx, x.expr)
		if e.kind == .Invalid { return }
		if e.kind != .Call && e.kind != .Builtin {
			err(ctx, n, "E0308", "this expression has no effect", "its value is not used")
			return
		}
		append(out, Stmt{kind = .Expr, span = span, x = e})
	case tree.Value_Decl:  check_local_decl(ctx, n, x, out)
	case tree.Assign_Stmt: check_assign(ctx, n, x, out)
	case tree.Block_Stmt:
		s := Stmt{node = n, kind = .Block, span = span, end = closing(ctx, n)}
		_, is_unsafe := ctx.file.annotations.unsafe_blocks[x.open]
		if is_unsafe { ctx.unsafe += 1 }
		// Only a labelled block can be left with `break`.
		append(&ctx.loops, Loop{name_of(ctx, x.label), n if x.label != 0 else 0, s.kind, false})
		s.body = check_block(ctx, n)
		pop(&ctx.loops)
		if is_unsafe { ctx.unsafe -= 1 }
		append(out, s)
	case tree.If_Stmt:
		old := push_scope(ctx)
		defer ctx.scope = old
		s := Stmt{node = n, kind = .If, span = span, end = closing(ctx, x.body)}
		append(&ctx.loops, Loop{name_of(ctx, x.label), n if x.label != 0 else 0, s.kind, false})
		defer pop(&ctx.loops)
		if x.init != 0 { s.init = check_stmts(ctx, {x.init}) }
		s.x = check_condition(ctx, x.cond)
		s.body = check_block(ctx, x.body)
		if x.else_stmt != 0 { s.els = check_block(ctx, x.else_stmt) }
		append(out, s)
	case tree.When_Stmt:
		if taken := when_branch(ctx, x); taken != 0 {
			if block, ok := data(ctx, taken).(tree.Block_Stmt); ok {
				for y in nodes(ctx, block.stmts) { check_stmt(ctx, y, out) }
			} else { check_stmt(ctx, taken, out) }
		}
	case tree.For_Stmt:
		old := push_scope(ctx)
		defer ctx.scope = old
		s := Stmt{node = n, kind = .For, span = span, end = closing(ctx, x.body)}
		if x.init != 0 { s.init = check_stmts(ctx, {x.init}) }
		if x.cond != 0 { s.x = check_condition(ctx, x.cond) }
		if x.post != 0 { s.post = check_stmts(ctx, {x.post}) }
		append(&ctx.loops, Loop{name_of(ctx, x.label), n, s.kind, true})
		s.body = check_block(ctx, x.body)
		pop(&ctx.loops)
		append(out, s)
	case tree.Range_Stmt:       check_range(ctx, n, x, out)
	case tree.Switch_Stmt:      check_switch(ctx, n, x, out)
	case tree.Type_Switch_Stmt: check_type_switch(ctx, n, x, out)
	case tree.Return_Stmt:      check_return(ctx, n, x, out)
	case tree.Branch_Stmt:
		s := Stmt{kind = .Break if x.is_break else .Continue, span = span}
		if ctx.in_defer && len(ctx.loops) == 0 {
			err(ctx, n, "E0308", "cannot leave a `defer` statement", "")
			return
		}
		want := name_of(ctx, x.label)
		#reverse for l in ctx.loops {
			if l.stmt == 0 || want != "" && l.label != want { continue }
			if s.kind == .Continue && !l.is_loop || want == "" && (l.kind == .Block || l.kind == .If) { continue }
			s.target = l.stmt
			break
		}
		if s.target == 0 {
			err(ctx, n, "E0268", fmt.aprintf("no enclosing loop%s to `%s`", fmt.tprintf(" labelled `%s`", want) if want != "" else "", "break" if x.is_break else "continue"), "outside of a loop")
			return
		}
		append(out, s)
	case tree.Defer_Stmt:
		saved, loops := ctx.in_defer, ctx.loops
		ctx.in_defer, ctx.loops = true, nil
		s := Stmt{kind = .Defer, span = span, end = span}
		is_unsafe := false
		if block, ok := data(ctx, x.stmt).(tree.Block_Stmt); ok { _, is_unsafe = ctx.file.annotations.unsafe_blocks[block.open] }
		if is_unsafe { ctx.unsafe += 1 }
		s.body = check_block(ctx, x.stmt)
		if is_unsafe { ctx.unsafe -= 1 }
		ctx.in_defer, ctx.loops = saved, loops
		append(out, s)
	case tree.Unsupported: unsupported(ctx, n, x.what)
	case tree.Import_Decl, tree.Foreign_Import_Decl, tree.Foreign_Block_Decl: err(ctx, n, "E0308", "only allowed at package level", "")
	case: unsupported(ctx, n, "this statement")
	}
}

@(private)
new_local :: proc(ctx: ^Ctx, n: Node_Id, t: ^Type) -> ^Local {
	name := name_of(ctx, n)
	if name == "" {
		err(ctx, n, "E0308", "expected a name", "")
		return nil
	}
	return new_clone(Local{name = name, type = t, span = span_of(ctx, n), mutable = true})
}

@(private)
let :: proc(out: ^[dynamic]Stmt, l: ^Local, value: ^Expr, span: Span) {
	append(out, Stmt{kind = .Let, span = span, local = l, x = value})
}

@(private)
check_local_decl :: proc(ctx: ^Ctx, n: Node_Id, d: tree.Value_Decl, out: ^[dynamic]Stmt) {
	span := span_of(ctx, n)
	names, given := nodes(ctx, d.names), nodes(ctx, d.values)
	if d.attributes.count > 0 { unsupported(ctx, n, "attributes on local declarations") }
	if !d.is_mutable {
		for at, i in names {
			name := name_of(ctx, at)
			if name == "" || i >= len(given) { continue }
			e := new_clone(Entity{name = name, span = span_of(ctx, at), pkg = ctx.info.pkg, expr = given[i], type_expr = d.type})
			e.cname = local_cname(ctx, fmt.aprintf("%s_at%d", name, e.span.start))
			ectx := new_clone(ctx^)
			ectx.loops = nil
			e.ctx = ectx
			classify(e, ctx)
			if old, dup := ctx.scope.names[name]; dup { label(error(ctx.c.sink, "E0428", e.span, fmt.aprintf("the name `%s` is declared twice", name), "declared again here"), ctx.c.sink, old.span, "first declared here") }
			ctx.scope.names[name] = e
			resolve(ctx.c, e)
			if e.kind == .Proc && !e.generic && e.inst != nil {
				if !e.inst.checked { use_inst(ctx, e.inst) }
				check_defaults(e)
			}
		}
		return
	}
	t := resolve_type(ctx, d.type) if d.type != 0 else nil
	if len(given) == 0 {
		for name in names {
			if l := new_local(ctx, name, t); l != nil {
				let(out, l, new_clone(Expr{kind = .Zero, type = t, span = l.span}), span)
				bind(ctx, l)
			}
		}
		return
	}
	values: [dynamic]^Expr
	if len(given) == 1 && len(names) > 1 {
		if !unpack(ctx, given[0], len(names), &values, out, span) {
			// Bind the names anyway: one mistake should not cascade into undeclared names.
			for _ in names { append(&values, bad(ctx, n)) }
		}
	} else if len(given) != len(names) {
		err(ctx, n, "E0308", fmt.aprintf("%d names, but %d values", len(names), len(given)), "")
		return
	} else {
		for v in given { append(&values, check_expr(ctx, v, t)) }
	}
	locals: [dynamic]^Local
	for name, i in names {
		v := convert(ctx, values[i], t if t != nil else default_type(values[i].type))
		if v.kind != .Invalid && (v.type.kind == .Void || v.type.kind == .Tuple) {
			err(ctx, n, "E0308", fmt.aprintf("cannot store `%s` in one variable", v.type.name), "expected a single value")
			v = bad(ctx, n)
		}
		l := new_local(ctx, name, v.type)
		if l == nil { continue }
		let(out, l, v, span)
		append(&locals, l)
	}
	for l in locals { bind(ctx, l) }
}

// Spreads a multi-valued expression over `count` targets through a hidden tuple variable.
@(private)
unpack :: proc(ctx: ^Ctx, n: Node_Id, count: int, values: ^[dynamic]^Expr, out: ^[dynamic]Stmt, span: Span) -> bool {
	inner := unparen(ctx, n)
	_, is_assertion := data(ctx, inner).(tree.Type_Assertion)
	_, is_index := data(ctx, inner).(tree.Index_Expr)
	e := check_pair(ctx, n) if is_assertion && count == 2 else check_expr(ctx, n)
	if e.kind == .Invalid { return false }
	if is_index && count == 2 && e.kind == .Index && e.a.type.kind == .Map {
		if needs_drop(e.type) { owned_in_map(ctx, n, e.type); return false }
		e = new_clone(Expr{kind = .Lookup, type = tuple_of({e.type, t_bool}), span = e.span, a = e.a, b = e.b})
	}
	if e.type.kind != .Tuple || len(e.type.fields) != count {
		have := len(e.type.fields) if e.type.kind == .Tuple else 1
		err(ctx, n, "E0308", fmt.aprintf("expected %d values, found %d", count, have), "")
		return false
	}
	l := new_clone(Local{name = "", type = e.type, span = e.span, mutable = true})
	let(out, l, e, span)
	for f, i in e.type.fields {
		base := new_clone(Expr{kind = .Local, type = e.type, span = e.span, local = l})
		append(values, new_clone(Expr{kind = .Field, type = f.type, span = e.span, a = base, index = i}))
	}
	return true
}

@(private)
is_blank :: proc(ctx: ^Ctx, n: Node_Id) -> bool { return name_of(ctx, n) == "_" }

@(private)
check_assign :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Assign_Stmt, out: ^[dynamic]Stmt) {
	span := span_of(ctx, n)
	left, right := nodes(ctx, x.lhs), nodes(ctx, x.rhs)
	target :: proc(ctx: ^Ctx, n: Node_Id) -> ^Expr {
		if is_blank(ctx, n) { return nil }
		e := check_expr(ctx, n)
		if e.kind == .Invalid { return e }
		if e.kind == .Index && e.a.type.kind == .Map && e.a.type.key == t_owned {
			// The map keeps this key, so it has to own it.
			x := data(ctx, unparen(ctx, n)).(tree.Index_Expr)
			e.b = convert(ctx, check_expr(ctx, x.index, t_owned), t_owned)
			if e.b.kind == .Invalid { return e.b }
		}
		if !require_mutable(ctx, n, e, "E0594", "assign to") { return bad(ctx, n) }
		if is_exclusive_slice(e) {
			help(err(ctx, n, "E0594", fmt.aprintf("cannot rebind the `inout` slice `%s`", describe(e)), "would redirect an exclusive borrow"), ctx.c.sink, "assign to its elements, or take a new slice in a local variable")
			return bad(ctx, n)
		}
		return e
	}
	if x.op != .None {
		if len(left) != 1 || len(right) != 1 { err(ctx, n, "E0308", "compound assignment takes one target and one value", ""); return }
		a := target(ctx, left[0])
		if a == nil { err(ctx, left[0], "E0308", "`_` has no value to update", ""); return }
		b := check_expr(ctx, right[0], a.type if a.kind != .Invalid else nil)
		e := binary(ctx, n, x.op, a, b)
		if e.kind == .Invalid { return }
		append(out, Stmt{kind = .Op_Assign, span = span, x = a, y = e.b, op = x.op})
		return
	}
	lhs := make([]^Expr, len(left))
	for l, i in left { lhs[i] = target(ctx, l) }
	values: [dynamic]^Expr
	first: [dynamic]Stmt
	if len(right) == 1 && len(left) > 1 {
		if !unpack(ctx, right[0], len(left), &values, &first, span) { return }
	} else if len(right) != len(left) {
		err(ctx, n, "E0308", fmt.aprintf("%d targets, but %d values", len(left), len(right)), "")
		return
	} else {
		for r, i in right { append(&values, check_expr(ctx, r, lhs[i].type if lhs[i] != nil && lhs[i].kind != .Invalid else nil)) }
	}
	for &v, i in values {
		v = convert(ctx, v, lhs[i].type if lhs[i] != nil else default_type(v.type))
		if v.kind == .Invalid { return }
	}
	append(out, Stmt{kind = .Assign, span = span, lhs = lhs, rhs = values[:], init = first[:]})
}

@(private)
range_bounds :: proc(ctx: ^Ctx, n: Node_Id, hint: ^Type) -> (lo, hi: ^Expr, inclusive, ok: bool) {
	b := data(ctx, unparen(ctx, n)).(tree.Binary_Expr) or_return
	#partial switch b.op {
	case .Range_Half:
	case .Range_Full: inclusive = true
	case: return
	}
	lo = check_expr(ctx, b.left, hint)
	hi = check_expr(ctx, b.right, hint)
	t := unify_operands(ctx, n, &lo, &hi)
	if is_untyped(t) {
		t = hint if hint != nil else default_type(t)
		lo, hi = convert(ctx, lo, t), convert(ctx, hi, t)
	}
	return lo, hi, inclusive, true
}

@(private)
loop_name :: proc(ctx: ^Ctx, vals: []Node_Id, i: int) -> (n: Node_Id, mode: Mode) {
	if i >= len(vals) { return 0, .None }
	n = vals[i]
	if a, ok := tree.mode_at(ctx.file, n); ok { return n, a.mode }
	if u, ok := data(ctx, n).(tree.Unary_Expr); ok && u.op == .And { return u.expr, .Inout }
	return n, .None
}

@(private)
check_range :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Range_Stmt, out: ^[dynamic]Stmt) {
	vals := nodes(ctx, x.vals)
	span := span_of(ctx, n)
	old := push_scope(ctx)
	defer ctx.scope = old
	s := Stmt{node = n, kind = .For_Range, span = span, end = closing(ctx, x.body)}
	if x.init != 0 { s.init = check_stmts(ctx, {x.init}) }
	name, mode := loop_name(ctx, vals, 0)
	index_name, index_mode := loop_name(ctx, vals, 1)
	if len(vals) > 2 || index_mode != .None && index_mode != .Inout { err(ctx, n, "E0308", "a loop binds an element and an index", ""); return }
	fixed :: proc(l: ^Local) { if l != nil { l.mutable, l.why_not = false, "loop variables are read-only" } }

	if lo, hi, inclusive, ok := range_bounds(ctx, x.expr, nil); ok {
		if index_mode != .None { err(ctx, n, "E0308", "a loop binds an element and an index", ""); return }
		s.x, s.y, s.inclusive = lo, hi, inclusive
		t := lo.type
		if lo.kind != .Invalid && hi.kind != .Invalid && t.kind != .Int && t.kind != .Rune {
			err(ctx, x.expr, "E0308", fmt.aprintf("cannot iterate over a range of `%s`", t.name), "expected integers")
			t = t_invalid
		}
		if name != 0 { s.local = new_local(ctx, name, t) } else { s.local = new_clone(Local{name = "", type = t, span = span}) }
		if index_name != 0 { s.index = new_local(ctx, index_name, t_int) }
	} else {
		s.kind = .For_Each
		s.x = check_expr(ctx, x.expr)
		t := s.x.type
		if t.kind == .Map {
			s.kind = .For_Map
			if mode == .Inout { help(err(ctx, n, "E0308", "the keys of a map cannot be changed", ""), ctx.c.sink, "write `for k, inout v in m`"); return }
			if index_mode == .Inout && !require_mutable(ctx, x.expr, s.x, "E0596", "borrow as `inout`") { return }
			s.local = new_local(ctx, name, t.key) if name != 0 else new_clone(Local{name = "", type = t.key, span = span})
			if s.local == nil { return }
			if !is_scalar(t.key) { s.local.ref = .Shared }
			fixed(s.local)
			bind(ctx, s.local)
			if index_name != 0 {
				s.index = new_local(ctx, index_name, t.elem)
				if s.index == nil { return }
				if index_mode == .Inout { s.index.ref = .Mut } else {
					if !is_scalar(t.elem) { s.index.ref = .Shared }
					fixed(s.index)
				}
				bind(ctx, s.index)
			}
			append(&ctx.loops, Loop{name_of(ctx, x.label), n, s.kind, true})
			s.body = check_block(ctx, x.body)
			pop(&ctx.loops)
			append(out, s)
			return
		}
		if index_mode != .None && t.kind != .Invalid { err(ctx, n, "E0308", "a loop binds an element and an index", ""); return }
		if t.text { t = t_string }
		#partial switch t.kind {
		case .Array, .Slice, .Dynamic: t = t.elem
		case .Invalid:
		case:
			if t.kind == .String { unsupported(ctx, x.expr, "iterating over the runes of a string") } else { err(ctx, x.expr, "E0308", fmt.aprintf("cannot iterate over `%s`", t.name), "expected an array, a slice or a range") }
			t = t_invalid
		}
		s.local = new_local(ctx, name, t) if name != 0 else new_clone(Local{name = "", type = t, span = span})
		if s.local != nil {
			if mode == .Inout {
				writable := is_exclusive_slice(s.x) if s.x.type.kind == .Slice else require_mutable(ctx, x.expr, s.x, "E0596", "borrow as `inout`")
				if s.x.type.kind == .Slice && !writable { err(ctx, x.expr, "E0596", "cannot iterate over a shared slice by `inout`", "a slice is a shared borrow of its elements") }
				s.local.ref = .Mut
			} else if t.kind != .Invalid && !is_scalar(t) {
				s.local.ref = .Shared
			}
		}
		if index_name != 0 { s.index = new_local(ctx, index_name, t_int) }
	}
	if s.local == nil { return }
	if s.local.ref != .Mut { fixed(s.local) }
	fixed(s.index)
	bind(ctx, s.local)
	if s.index != nil { bind(ctx, s.index) }
	append(&ctx.loops, Loop{name_of(ctx, x.label), n, s.kind, true})
	s.body = check_block(ctx, x.body)
	pop(&ctx.loops)
	append(out, s)
}

@(private)
check_switch :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Switch_Stmt, out: ^[dynamic]Stmt) {
	old := push_scope(ctx)
	defer ctx.scope = old
	s := Stmt{node = n, kind = .Switch, span = span_of(ctx, n), end = closing(ctx, x.body)}
	if x.init != 0 { s.init = check_stmts(ctx, {x.init}) }
	s.x = check_expr(ctx, x.cond) if x.cond != 0 else new_clone(Expr{kind = .Const_Bool, type = t_bool, flag = true, span = s.span})
	s.x = view(convert(ctx, s.x, default_type(s.x.type)))
	t := s.x.type
	if t.kind == .Union {
		help(err(ctx, x.cond, "E0308", fmt.aprintf("cannot compare the union `%s` against values", t.name), "a tagged union"), ctx.c.sink, "switch on its variants with `switch v in x { case T: ... }`")
		return
	}
	#partial switch t.kind {
	case .Bool, .Int, .Float, .Rune, .String, .Enum, .Invalid:
	case: err(ctx, x.cond, "E0308", fmt.aprintf("cannot switch on `%s`", t.name), "")
	}
	append(&ctx.loops, Loop{name_of(ctx, x.label), n, s.kind, false})
	defer pop(&ctx.loops)
	cases: [dynamic]Case
	covered: map[i128]Span
	has_default := false
	valid := t.kind != .Invalid
	for c in nodes(ctx, data(ctx, x.body).(tree.Block_Stmt).stmts) {
		clause, ok := data(ctx, c).(tree.Case_Clause)
		if !ok { continue }
		k := Case{span = span_of(ctx, c), is_default = clause.list.count == 0}
		has_default ||= k.is_default
		values: [dynamic]Case_Value
		for v in nodes(ctx, clause.list) {
			cv: Case_Value
			if lo, hi, inclusive, is_range := range_bounds(ctx, v, t); is_range {
				cv = {convert(ctx, lo, t), convert(ctx, hi, t), inclusive}
				valid &&= cv.hi.kind != .Invalid
			} else {
				cv = {lo = convert(ctx, check_expr(ctx, v, t), t)}
			}
			valid &&= cv.lo.kind != .Invalid
			if cv.hi != nil && t.kind == .Enum && cv.lo.kind == .Const_Int && cv.hi.kind == .Const_Int {
				for m in t.members {
					if m.value < cv.lo.int_val || m.value > cv.hi.int_val || m.value == cv.hi.int_val && !cv.inclusive || m.value in covered { continue }
					covered[m.value] = cv.lo.span
				}
			}
			if cv.hi == nil && cv.lo.kind == .Const_Int {
				if first, dup := covered[cv.lo.int_val]; dup { label(err(ctx, v, "E0428", "duplicate case", "already handled"), ctx.c.sink, first, "first handled here") } else { covered[cv.lo.int_val] = cv.lo.span }
			}
			append(&values, cv)
		}
		k.values = values[:]
		inner := push_scope(ctx)
		k.body = check_stmts(ctx, nodes(ctx, clause.body))
		ctx.scope = inner
		append(&cases, k)
	}
	s.cases = cases[:]
	if t.kind == .Enum && !has_default && !x.partial && valid {
		missing: [dynamic]string
		for m in t.members { if m.value not_in covered { append(&missing, fmt.aprintf("`.%s`", m.name)) } }
		if len(missing) > 0 { report_missing(ctx, x.cond, "enum", t, missing[:]) }
		s.exhaustive = true
	}
	append(out, s)
}

@(private)
report_missing :: proc(ctx: ^Ctx, n: Node_Id, what: string, t: ^Type, missing: []string) {
	list := strings.join(missing, ", ")
	d := err(ctx, n, "E0004", fmt.aprintf("non-exhaustive switch on %s `%s`: %s not handled", what, t.name, list), fmt.aprintf("not covered: %s", list))
	if t.entity != nil { label(d, ctx.c.sink, t.entity.span, fmt.aprintf("%s declared here", what)) }
	help(d, ctx.c.sink, "add the missing cases, a default `case:`, or mark the switch `#partial`")
}

@(private)
check_type_switch :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Type_Switch_Stmt, out: ^[dynamic]Stmt) {
	s := Stmt{node = n, kind = .Type_Switch, span = span_of(ctx, n), end = closing(ctx, x.body)}
	tag, ok := data(ctx, x.tag).(tree.Assign_Stmt)
	if !ok || tag.rhs.count != 1 { unsupported(ctx, n, "this form of type switch"); return }
	name, mode := loop_name(ctx, nodes(ctx, tag.lhs), 0)
	value := nodes(ctx, tag.rhs)[0]
	s.x = check_expr(ctx, value)
	t := s.x.type
	if t.kind == .Invalid { return }
	if t.kind != .Union {
		err(ctx, value, "E0308", fmt.aprintf("cannot switch on the variants of `%s`", t.name), "not a union")
		return
	}
	if mode == .Inout && !require_mutable(ctx, value, s.x, "E0596", "borrow as `inout`") { return }
	append(&ctx.loops, Loop{name_of(ctx, x.label), n, s.kind, false})
	defer pop(&ctx.loops)
	cases: [dynamic]Case
	covered: map[int]Span
	has_default, valid := false, true
	for c in nodes(ctx, data(ctx, x.body).(tree.Block_Stmt).stmts) {
		clause, is_clause := data(ctx, c).(tree.Case_Clause)
		if !is_clause { continue }
		k := Case{span = span_of(ctx, c), is_default = clause.list.count == 0}
		has_default ||= k.is_default
		variants: [dynamic]int
		for v in nodes(ctx, clause.list) {
			index := -2
			if name_of(ctx, v) == "nil" {
				index = -1
				if t.no_nil {
					err(ctx, v, "E0308", fmt.aprintf("`%s` is a `#no_nil` union", t.name), "can never match")
					valid = false
					continue
				}
			} else {
				vt := resolve_type(ctx, v)
				if vt.kind == .Invalid { valid = false; continue }
				for u, i in t.variants { if u == vt { index = i } }
				if index == -2 {
					err(ctx, v, "E0308", fmt.aprintf("`%s` is not a variant of `%s`", vt.name, t.name), "can never match")
					valid = false
					continue
				}
			}
			if first, dup := covered[index]; dup { label(err(ctx, v, "E0428", "duplicate case", "already handled"), ctx.c.sink, first, "first handled here") } else { covered[index] = span_of(ctx, v) }
			append(&variants, index)
		}
		k.variants = variants[:]
		inner := push_scope(ctx)
		if name != 0 && !is_blank(ctx, name) {
			// One variant binds its payload; several, or the default, bind the whole union.
			bt := t.variants[variants[0]] if len(variants) == 1 && variants[0] >= 0 else t
			if l := new_local(ctx, name, bt); l != nil {
				l.mutable, l.why_not = false, "it is a read-only view of the union's value"
				if mode == .Inout { l.ref = .Mut } else if !is_scalar(bt) { l.ref = .Shared }
				k.binding = l
				bind(ctx, l)
			}
		}
		k.body = check_stmts(ctx, nodes(ctx, clause.body))
		ctx.scope = inner
		append(&cases, k)
	}
	s.cases = cases[:]
	if !has_default && !x.partial && valid {
		missing: [dynamic]string
		for v, i in t.variants { if i not_in covered { append(&missing, fmt.aprintf("`%s`", v.name)) } }
		if len(missing) > 0 { report_missing(ctx, value, "tagged union", t, missing[:]) }
	}
	s.exhaustive = !has_default && len(covered) == len(t.variants) + (0 if t.no_nil else 1)
	append(out, s)
}

@(private)
check_return :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Return_Stmt, out: ^[dynamic]Stmt) {
	span := span_of(ctx, n)
	if ctx.in_defer { err(ctx, n, "E0308", "cannot return from a `defer` statement", ""); return }
	s := Stmt{kind = .Return, span = span}
	want := ctx.inst.type.result
	defer append(out, s)
	results := nodes(ctx, x.results)
	if len(results) == 0 {
		if want.kind == .Void { return }
		if ctx.inst.results == nil {
			err(ctx, n, "E0308", fmt.aprintf("missing return value of type `%s`", want.name), "returns nothing")
			return
		}
		list := make([]^Expr, len(ctx.inst.results))
		for l, i in ctx.inst.results { list[i] = new_clone(Expr{kind = .Local, type = l.type, span = span, local = l}) }
		s.rhs = list
		return
	}
	count := 0 if want.kind == .Void else len(want.fields) if want.kind == .Tuple else 1
	if len(results) == 1 && count > 1 {
		e := check_expr(ctx, results[0])
		if e.kind == .Invalid { return }
		if e.type != want { mismatch(ctx, e, want); return }
		s.x = e
		return
	}
	if len(results) != count {
		err(ctx, n, "E0308", fmt.aprintf("expected %d return value%s, found %d", count, "" if count == 1 else "s", len(results)), fmt.aprintf("procedure returns `%s`", want.name))
		return
	}
	list := make([]^Expr, count)
	for r, i in results {
		t := want.fields[i].type if want.kind == .Tuple else want
		list[i] = convert(ctx, check_expr(ctx, r, t), t)
	}
	s.rhs = list
}
