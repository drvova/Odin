package sema

import "core:fmt"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strings"
import "tree"

@(private)
check_body :: proc(c: ^Checker, inst: ^Proc_Inst) {
	inst.checked = true
	if inst.lit.body == nil {
		error(c.sink, "E0308", inst.span, fmt.aprintf("procedure `%s` has no body", inst.name), "only foreign procedures may omit it")
		return
	}
	ctx := new_clone(inst.outer^)
	ctx.env = inst.env if inst.env != nil else inst.outer.env
	ctx.inst = inst
	ctx.unsafe, ctx.loops, ctx.in_defer, ctx.foreign_sig = 0, nil, false, false
	ctx.scope = new_clone(Scope{parent = inst.outer.scope, boundary = true})
	if inst.lit.type.calling_convention != nil {
		if cc, ok := inst.lit.type.calling_convention.(string); ok { err(ctx, inst.lit.type, "E0658", fmt.aprintf("calling convention %s: not supported by Safe Odin yet", cc), "") }
	}
	params := make([]^Local, len(inst.type.params))
	names := slots_of(inst.lit.type)
	next := 0
	for s in names {
		if s.binds != "" { continue }
		p := inst.type.params[next]
		l := new_clone(Local{name = s.name, type = p.type, span = p.span, mode = p.mode, why_not = "`in` parameters are read-only"})
		// Interned procedure types may carry another declaration's spans.
		if span, ok := param_span(ctx, inst.lit.type, next); ok { l.span = span }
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
	if r := inst.lit.type.results; r != nil {
		results: [dynamic]^Local
		index := 0
		named := false
		for f in r.list { for name in f.names { named ||= !is_blank(name) } }
		for f in r.list {
			for name in f.names {
				if id, ok := name.derived.(^ast.Ident); ok && named {
					t := inst.type.result.fields[index].type if inst.type.result.kind == .Tuple else inst.type.result
					l := new_clone(Local{name = id.name, type = t, span = tree.node_span(ctx.file, name), mutable = true})
					append(&results, l)
					bind(ctx, l)
				}
				index += 1
			}
		}
		if len(results) == index { inst.results = results[:] }
	}
	block, ok := inst.lit.body.derived.(^ast.Block_Stmt)
	if !ok { return }
	inst.end = closing(ctx, block)
	inst.body = check_block(ctx, block)
}

@(private)
param_span :: proc(ctx: ^Ctx, t: ^ast.Proc_Type, index: int) -> (Span, bool) {
	i := 0
	for f in t.params.list {
		if poly_name_only(f) { continue }
		for n in f.names {
			if i == index { return tree.node_span(ctx.file, n), true }
			i += 1
		}
	}
	return {}, false
}

@(private)
bind :: proc(ctx: ^Ctx, l: ^Local) {
	if l.name == "_" || l.name == "" { return }
	if old, dup := ctx.scope.names[l.name]; dup {
		label(error(ctx.c.sink, "E0428", l.span, fmt.aprintf("the name `%s` is declared twice", l.name), "declared again here"), old.span, "first declared here")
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
closing :: proc(ctx: ^Ctx, n: ^ast.Node) -> Span {
	s := tree.node_span(ctx.file, n)
	if block, ok := n.derived.(^ast.Block_Stmt); ok && !block.uses_do {
		return {s.file, block.close.offset, block.close.offset+1}
	}
	return {s.file, max(s.start, s.end-1), s.end}
}

@(private)
check_block :: proc(ctx: ^Ctx, n: ^ast.Stmt) -> []^Stmt {
	if !enter(ctx, n) { return nil }
	defer leave(ctx)
	old := push_scope(ctx)
	defer ctx.scope = old
	if block, ok := n.derived.(^ast.Block_Stmt); ok { return check_stmts(ctx, block.stmts) }
	return check_stmts(ctx, {n})
}

@(private)
check_stmts :: proc(ctx: ^Ctx, list: []^ast.Stmt) -> []^Stmt {
	out: [dynamic]^Stmt
	for s in list { check_stmt(ctx, s, &out) }
	return out[:]
}

@(private)
label_name :: proc(n: ^ast.Expr) -> string {
	if n == nil { return "" }
	id, ok := n.derived.(^ast.Ident)
	return id.name if ok else ""
}

@(private)
check_stmt :: proc(ctx: ^Ctx, n: ^ast.Stmt, out: ^[dynamic]^Stmt) {
	span := tree.node_span(ctx.file, n)
	#partial switch x in n.derived_stmt {
	case ^ast.Empty_Stmt, ^ast.Bad_Stmt:
	case ^ast.Expr_Stmt:
		e := check_expr(ctx, x.expr)
		if e.kind == .Invalid { return }
		if e.kind != .Call && e.kind != .Builtin {
			err(ctx, n, "E0308", "this expression has no effect", "its value is not used")
			return
		}
		append(out, new_clone(Stmt{kind = .Expr, span = span, x = e}))
	case ^ast.Value_Decl:  check_local_decl(ctx, x, out)
	case ^ast.Assign_Stmt: check_assign(ctx, x, out)
	case ^ast.Block_Stmt:
		s := new_clone(Stmt{kind = .Block, span = span, end = closing(ctx, n)})
		_, is_unsafe := ctx.file.annotations.unsafe_blocks[x.open.offset]
		if is_unsafe { ctx.unsafe += 1 }
		append(&ctx.loops, Loop{label_name(x.label), s, false})
		if x.label == nil { ctx.loops[len(ctx.loops)-1].stmt = nil } // only a labelled block can be left with `break`
		s.body = check_block(ctx, n)
		pop(&ctx.loops)
		if is_unsafe { ctx.unsafe -= 1 }
		append(out, s)
	case ^ast.If_Stmt:
		old := push_scope(ctx)
		defer ctx.scope = old
		s := new_clone(Stmt{kind = .If, span = span, end = closing(ctx, x.body)})
		append(&ctx.loops, Loop{label_name(x.label), s if x.label != nil else nil, false})
		defer pop(&ctx.loops)
		if x.init != nil { s.init = check_stmts(ctx, {x.init}) }
		s.x = check_condition(ctx, x.cond)
		s.body = check_block(ctx, x.body)
		if x.else_stmt != nil { s.els = check_block(ctx, x.else_stmt) }
		append(out, s)
	case ^ast.When_Stmt:
		if taken := when_branch(ctx, x); taken != nil {
			if block, ok := taken.derived.(^ast.Block_Stmt); ok {
				for y in block.stmts { check_stmt(ctx, y, out) }
			} else { check_stmt(ctx, taken, out) }
		}
	case ^ast.For_Stmt:
		if len(x.unroll_args) > 0 { unsupported(ctx, n, "`#unroll`") }
		old := push_scope(ctx)
		defer ctx.scope = old
		s := new_clone(Stmt{kind = .For, span = span, end = closing(ctx, x.body)})
		if x.init != nil { s.init = check_stmts(ctx, {x.init}) }
		if x.cond != nil { s.x = check_condition(ctx, x.cond) }
		if x.post != nil { s.post = check_stmts(ctx, {x.post}) }
		append(&ctx.loops, Loop{label_name(x.label), s, true})
		s.body = check_block(ctx, x.body)
		pop(&ctx.loops)
		append(out, s)
	case ^ast.Range_Stmt:       check_range(ctx, x, out)
	case ^ast.Switch_Stmt:      check_switch(ctx, x, out)
	case ^ast.Type_Switch_Stmt: check_type_switch(ctx, x, out)
	case ^ast.Return_Stmt:      check_return(ctx, x, out)
	case ^ast.Branch_Stmt:
		s := new_clone(Stmt{span = span})
		#partial switch x.tok.kind {
		case .Break:    s.kind = .Break
		case .Continue: s.kind = .Continue
		case:
			unsupported(ctx, n, "`fallthrough`")
			return
		}
		if ctx.in_defer && len(ctx.loops) == 0 {
			err(ctx, n, "E0308", "cannot leave a `defer` statement", "")
			return
		}
		want := x.label.name if x.label != nil else ""
		#reverse for l in ctx.loops {
			if l.stmt == nil || want != "" && l.label != want { continue }
			if s.kind == .Continue && !l.is_loop || want == "" && (l.stmt.kind == .Block || l.stmt.kind == .If) { continue }
			s.target = l.stmt
			break
		}
		if s.target == nil {
			err(ctx, n, "E0268", fmt.aprintf("no enclosing loop%s to `%s`", fmt.tprintf(" labelled `%s`", want) if want != "" else "", x.tok.text), "outside of a loop")
			return
		}
		append(out, s)
	case ^ast.Defer_Stmt:
		saved, loops := ctx.in_defer, ctx.loops
		ctx.in_defer, ctx.loops = true, nil
		s := new_clone(Stmt{kind = .Defer, span = span, end = span})
		is_unsafe := false
		if block, ok := x.stmt.derived.(^ast.Block_Stmt); ok { _, is_unsafe = ctx.file.annotations.unsafe_blocks[block.open.offset] }
		if is_unsafe { ctx.unsafe += 1 }
		s.body = check_block(ctx, x.stmt)
		if is_unsafe { ctx.unsafe -= 1 }
		ctx.in_defer, ctx.loops = saved, loops
		append(out, s)
	case ^ast.Tag_Stmt:   unsupported(ctx, n, fmt.aprintf("directive `#%s`", x.name))
	case ^ast.Using_Stmt: unsupported(ctx, n, "`using`")
	case ^ast.Import_Decl, ^ast.Foreign_Import_Decl, ^ast.Foreign_Block_Decl: err(ctx, n, "E0308", "only allowed at package level", "")
	case: unsupported(ctx, n, "this statement")
	}
}

@(private)
new_local :: proc(ctx: ^Ctx, n: ^ast.Expr, t: ^Type) -> ^Local {
	id, ok := n.derived.(^ast.Ident)
	if !ok {
		err(ctx, n, "E0308", "expected a name", "")
		return nil
	}
	return new_clone(Local{name = id.name, type = t, span = tree.node_span(ctx.file, n), mutable = true})
}

@(private)
let :: proc(out: ^[dynamic]^Stmt, l: ^Local, value: ^Expr, span: Span) {
	append(out, new_clone(Stmt{kind = .Let, span = span, local = l, x = value}))
}

@(private)
check_local_decl :: proc(ctx: ^Ctx, d: ^ast.Value_Decl, out: ^[dynamic]^Stmt) {
	span := tree.node_span(ctx.file, d)
	if len(d.attributes) > 0 { unsupported(ctx, d, "attributes on local declarations") }
	if !d.is_mutable {
		for name, i in d.names {
			id, ok := name.derived.(^ast.Ident)
			if !ok || i >= len(d.values) { continue }
			e := new_clone(Entity{name = id.name, span = tree.node_span(ctx.file, name), pkg = ctx.info.pkg, expr = d.values[i], type_expr = d.type})
			e.cname = local_cname(ctx, fmt.aprintf("%s_at%d", id.name, name.pos.offset))
			ectx := new_clone(ctx^)
			ectx.loops = nil
			e.ctx = ectx
			classify(e, ctx)
			if old, dup := ctx.scope.names[id.name]; dup { label(error(ctx.c.sink, "E0428", e.span, fmt.aprintf("the name `%s` is declared twice", id.name), "declared again here"), old.span, "first declared here") }
			ctx.scope.names[id.name] = e
			resolve(ctx.c, e)
			if e.kind == .Proc && !e.generic && e.inst != nil && !e.inst.checked { use_inst(ctx, e.inst) }
		}
		return
	}
	t := resolve_type(ctx, d.type) if d.type != nil else nil
	if len(d.values) == 0 {
		for name in d.names {
			if l := new_local(ctx, name, t); l != nil {
				let(out, l, new_clone(Expr{kind = .Zero, type = t, span = l.span}), span)
				bind(ctx, l)
			}
		}
		return
	}
	values: [dynamic]^Expr
	if len(d.values) == 1 && len(d.names) > 1 {
		if !unpack(ctx, d.values[0], len(d.names), &values, out, span) {
			// Bind the names anyway: one mistake should not cascade into undeclared names.
			for _ in d.names { append(&values, bad(ctx, d)) }
		}
	} else if len(d.values) != len(d.names) {
		err(ctx, d, "E0308", fmt.aprintf("%d names, but %d values", len(d.names), len(d.values)), "")
		return
	} else {
		for v in d.values { append(&values, check_expr(ctx, v, t)) }
	}
	locals: [dynamic]^Local
	for name, i in d.names {
		v := convert(ctx, values[i], t if t != nil else default_type(values[i].type))
		if v.kind != .Invalid && (v.type.kind == .Void || v.type.kind == .Tuple) {
			err(ctx, d, "E0308", fmt.aprintf("cannot store `%s` in one variable", v.type.name), "expected a single value")
			v = bad(ctx, d)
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
unpack :: proc(ctx: ^Ctx, n: ^ast.Expr, count: int, values: ^[dynamic]^Expr, out: ^[dynamic]^Stmt, span: Span) -> bool {
	inner := ast.unparen_expr(n)
	_, is_assertion := inner.derived.(^ast.Type_Assertion)
	e := check_pair(ctx, n) if is_assertion && count == 2 else check_expr(ctx, n)
	if e.kind == .Invalid { return false }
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
is_blank :: proc(n: ^ast.Expr) -> bool {
	id, ok := n.derived.(^ast.Ident)
	return ok && id.name == "_"
}

@(private)
check_assign :: proc(ctx: ^Ctx, n: ^ast.Assign_Stmt, out: ^[dynamic]^Stmt) {
	span := tree.node_span(ctx.file, n)
	target :: proc(ctx: ^Ctx, n: ^ast.Expr) -> ^Expr {
		if is_blank(n) { return nil }
		e := check_expr(ctx, n)
		if e.kind == .Invalid { return e }
		if !require_mutable(ctx, n, e, "E0594", "assign to") { return bad(ctx, n) }
		if is_exclusive_slice(e) {
			help(err(ctx, n, "E0594", fmt.aprintf("cannot rebind the `inout` slice `%s`", describe(e)), "would redirect an exclusive borrow"), "assign to its elements, or take a new slice in a local variable")
			return bad(ctx, n)
		}
		return e
	}
	if n.op.kind != .Eq {
		op: Op
		#partial switch n.op.kind {
		case .Add_Eq: op = .Add
		case .Sub_Eq: op = .Sub
		case .Mul_Eq: op = .Mul
		case .Quo_Eq: op = .Quo
		case .Mod_Eq: op = .Mod
		case .Mod_Mod_Eq: op = .Mod_Mod
		case .And_Eq: op = .And
		case .Or_Eq:  op = .Or
		case .Xor_Eq: op = .Xor
		case .And_Not_Eq: op = .And_Not
		case .Shl_Eq: op = .Shl
		case .Shr_Eq: op = .Shr
		case .Cmp_And_Eq: op = .Cmp_And
		case .Cmp_Or_Eq:  op = .Cmp_Or
		case: unsupported(ctx, n, "this assignment"); return
		}
		if len(n.lhs) != 1 || len(n.rhs) != 1 { err(ctx, n, "E0308", "compound assignment takes one target and one value", ""); return }
		a := target(ctx, n.lhs[0])
		if a == nil { err(ctx, n.lhs[0], "E0308", "`_` has no value to update", ""); return }
		b := check_expr(ctx, n.rhs[0], a.type if a.kind != .Invalid else nil)
		e := binary(ctx, n, op, tokenizer.tokens[op], a, b)
		if e.kind == .Invalid { return }
		append(out, new_clone(Stmt{kind = .Op_Assign, span = span, x = a, y = e.b, op = op}))
		return
	}
	lhs := make([]^Expr, len(n.lhs))
	for l, i in n.lhs { lhs[i] = target(ctx, l) }
	values: [dynamic]^Expr
	first: [dynamic]^Stmt
	if len(n.rhs) == 1 && len(n.lhs) > 1 {
		if !unpack(ctx, n.rhs[0], len(n.lhs), &values, &first, span) { return }
	} else if len(n.rhs) != len(n.lhs) {
		err(ctx, n, "E0308", fmt.aprintf("%d targets, but %d values", len(n.lhs), len(n.rhs)), "")
		return
	} else {
		for r, i in n.rhs { append(&values, check_expr(ctx, r, lhs[i].type if lhs[i] != nil && lhs[i].kind != .Invalid else nil)) }
	}
	for &v, i in values {
		v = convert(ctx, v, lhs[i].type if lhs[i] != nil else default_type(v.type))
		if v.kind == .Invalid { return }
	}
	append(out, new_clone(Stmt{kind = .Assign, span = span, lhs = lhs, rhs = values[:], init = first[:]}))
}

@(private)
range_bounds :: proc(ctx: ^Ctx, n: ^ast.Expr, hint: ^Type) -> (lo, hi: ^Expr, inclusive, ok: bool) {
	b := ast.unparen_expr(n).derived.(^ast.Binary_Expr) or_return
	#partial switch b.op.kind {
	case .Range_Half:
	case .Range_Full, .Ellipsis: inclusive = true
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
loop_name :: proc(ctx: ^Ctx, vals: []^ast.Expr, i: int) -> (n: ^ast.Expr, mode: Mode) {
	if i >= len(vals) { return nil, .None }
	n = vals[i]
	if a, ok := tree.mode_at(ctx.file, n); ok { return n, a.mode }
	if u, ok := n.derived.(^ast.Unary_Expr); ok && u.op.kind == .And { return u.expr, .Inout }
	return n, .None
}

@(private)
check_range :: proc(ctx: ^Ctx, n: ^ast.Range_Stmt, out: ^[dynamic]^Stmt) {
	if n.unroll || n.reverse { unsupported(ctx, n, "`#unroll` and `#reverse`") }
	span := tree.node_span(ctx.file, n)
	old := push_scope(ctx)
	defer ctx.scope = old
	s := new_clone(Stmt{kind = .For_Range, span = span, end = closing(ctx, n.body)})
	if n.init != nil { s.init = check_stmts(ctx, {n.init}) }
	name, mode := loop_name(ctx, n.vals, 0)
	index_name, index_mode := loop_name(ctx, n.vals, 1)
	if len(n.vals) > 2 || index_mode != .None { err(ctx, n, "E0308", "a loop binds an element and an index", ""); return }
	fixed :: proc(l: ^Local) { if l != nil { l.mutable, l.why_not = false, "loop variables are read-only" } }

	if lo, hi, inclusive, ok := range_bounds(ctx, n.expr, nil); ok {
		s.x, s.y, s.inclusive = lo, hi, inclusive
		t := lo.type
		if lo.kind != .Invalid && hi.kind != .Invalid && t.kind != .Int && t.kind != .Rune {
			err(ctx, n.expr, "E0308", fmt.aprintf("cannot iterate over a range of `%s`", t.name), "expected integers")
			t = t_invalid
		}
		if name != nil { s.local = new_local(ctx, name, t) } else { s.local = new_clone(Local{name = "", type = t, span = span}) }
		if index_name != nil { s.index = new_local(ctx, index_name, t_int) }
	} else {
		s.kind = .For_Each
		s.x = check_expr(ctx, n.expr)
		t := s.x.type
		#partial switch t.kind {
		case .Array, .Slice, .Dynamic: t = t.elem
		case .Invalid:
		case:
			if t.kind == .String { unsupported(ctx, n.expr, "iterating over the runes of a string") } else { err(ctx, n.expr, "E0308", fmt.aprintf("cannot iterate over `%s`", t.name), "expected an array, a slice or a range") }
			t = t_invalid
		}
		s.local = new_local(ctx, name, t) if name != nil else new_clone(Local{name = "", type = t, span = span})
		if s.local != nil {
			if mode == .Inout {
				writable := is_exclusive_slice(s.x) if s.x.type.kind == .Slice else require_mutable(ctx, n.expr, s.x, "E0596", "borrow as `inout`")
				if s.x.type.kind == .Slice && !writable { err(ctx, n.expr, "E0596", "cannot iterate over a shared slice by `inout`", "a slice is a shared borrow of its elements") }
				s.local.ref = .Mut
			} else if t.kind != .Invalid && !is_scalar(t) {
				s.local.ref = .Shared
			}
		}
		if index_name != nil { s.index = new_local(ctx, index_name, t_int) }
	}
	if s.local == nil { return }
	if s.local.ref != .Mut { fixed(s.local) }
	fixed(s.index)
	bind(ctx, s.local)
	if s.index != nil { bind(ctx, s.index) }
	append(&ctx.loops, Loop{label_name(n.label), s, true})
	s.body = check_block(ctx, n.body)
	pop(&ctx.loops)
	append(out, s)
}

@(private)
check_switch :: proc(ctx: ^Ctx, n: ^ast.Switch_Stmt, out: ^[dynamic]^Stmt) {
	old := push_scope(ctx)
	defer ctx.scope = old
	s := new_clone(Stmt{kind = .Switch, span = tree.node_span(ctx.file, n), end = closing(ctx, n.body)})
	if n.init != nil { s.init = check_stmts(ctx, {n.init}) }
	s.x = check_expr(ctx, n.cond) if n.cond != nil else new_clone(Expr{kind = .Const_Bool, type = t_bool, flag = true, span = s.span})
	s.x = convert(ctx, s.x, default_type(s.x.type))
	t := s.x.type
	if t.kind == .Union {
		help(err(ctx, n.cond, "E0308", fmt.aprintf("cannot compare the union `%s` against values", t.name), "a tagged union"), "switch on its variants with `switch v in x { case T: ... }`")
		return
	}
	#partial switch t.kind {
	case .Bool, .Int, .Float, .Rune, .String, .Enum, .Invalid:
	case: err(ctx, n.cond, "E0308", fmt.aprintf("cannot switch on `%s`", t.name), "")
	}
	append(&ctx.loops, Loop{label_name(n.label), s, false})
	defer pop(&ctx.loops)
	cases: [dynamic]Case
	covered: map[i128]Span
	has_default := false
	valid := t.kind != .Invalid
	for c in n.body.derived.(^ast.Block_Stmt).stmts {
		clause, ok := c.derived.(^ast.Case_Clause)
		if !ok { continue }
		k := Case{span = tree.node_span(ctx.file, clause), is_default = len(clause.list) == 0}
		has_default ||= k.is_default
		values: [dynamic]Case_Value
		for v in clause.list {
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
				if first, dup := covered[cv.lo.int_val]; dup { label(err(ctx, v, "E0428", "duplicate case", "already handled"), first, "first handled here") } else { covered[cv.lo.int_val] = cv.lo.span }
			}
			append(&values, cv)
		}
		k.values = values[:]
		inner := push_scope(ctx)
		k.body = check_stmts(ctx, clause.body)
		ctx.scope = inner
		append(&cases, k)
	}
	s.cases = cases[:]
	if t.kind == .Enum && !has_default && !n.partial && valid {
		missing: [dynamic]string
		for m in t.members { if m.value not_in covered { append(&missing, fmt.aprintf("`.%s`", m.name)) } }
		if len(missing) > 0 { report_missing(ctx, n.cond, "enum", t, missing[:]) }
		s.exhaustive = true
	}
	append(out, s)
}

@(private)
report_missing :: proc(ctx: ^Ctx, n: ^ast.Node, what: string, t: ^Type, missing: []string) {
	list := strings.join(missing, ", ")
	d := err(ctx, n, "E0004", fmt.aprintf("non-exhaustive switch on %s `%s`: %s not handled", what, t.name, list), fmt.aprintf("not covered: %s", list))
	if t.entity != nil { label(d, t.entity.span, fmt.aprintf("%s declared here", what)) }
	help(d, "add the missing cases, a default `case:`, or mark the switch `#partial`")
}

@(private)
check_type_switch :: proc(ctx: ^Ctx, n: ^ast.Type_Switch_Stmt, out: ^[dynamic]^Stmt) {
	s := new_clone(Stmt{kind = .Type_Switch, span = tree.node_span(ctx.file, n), end = closing(ctx, n.body)})
	tag, ok := n.tag.derived.(^ast.Assign_Stmt)
	if !ok || len(tag.rhs) != 1 { unsupported(ctx, n, "this form of type switch"); return }
	name, mode := loop_name(ctx, tag.lhs, 0)
	s.x = check_expr(ctx, tag.rhs[0])
	t := s.x.type
	if t.kind == .Invalid { return }
	if t.kind != .Union {
		err(ctx, tag.rhs[0], "E0308", fmt.aprintf("cannot switch on the variants of `%s`", t.name), "not a union")
		return
	}
	if mode == .Inout && !require_mutable(ctx, tag.rhs[0], s.x, "E0596", "borrow as `inout`") { return }
	append(&ctx.loops, Loop{label_name(n.label), s, false})
	defer pop(&ctx.loops)
	cases: [dynamic]Case
	covered: map[int]Span
	has_default, valid := false, true
	for c in n.body.derived.(^ast.Block_Stmt).stmts {
		clause, is_clause := c.derived.(^ast.Case_Clause)
		if !is_clause { continue }
		k := Case{span = tree.node_span(ctx.file, clause), is_default = len(clause.list) == 0}
		has_default ||= k.is_default
		variants: [dynamic]int
		for v in clause.list {
			index := -2
			if id, is_ident := v.derived.(^ast.Ident); is_ident && id.name == "nil" {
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
			if first, dup := covered[index]; dup { label(err(ctx, v, "E0428", "duplicate case", "already handled"), first, "first handled here") } else { covered[index] = tree.node_span(ctx.file, v) }
			append(&variants, index)
		}
		k.variants = variants[:]
		inner := push_scope(ctx)
		if name != nil && !is_blank(name) {
			// One variant binds its payload; several, or the default, bind the whole union.
			bt := t.variants[variants[0]] if len(variants) == 1 && variants[0] >= 0 else t
			if l := new_local(ctx, name, bt); l != nil {
				l.mutable, l.why_not = false, "it is a read-only view of the union's value"
				if mode == .Inout { l.ref = .Mut } else if !is_scalar(bt) { l.ref = .Shared }
				k.binding = l
				bind(ctx, l)
			}
		}
		k.body = check_stmts(ctx, clause.body)
		ctx.scope = inner
		append(&cases, k)
	}
	s.cases = cases[:]
	if !has_default && !n.partial && valid {
		missing: [dynamic]string
		for v, i in t.variants { if i not_in covered { append(&missing, fmt.aprintf("`%s`", v.name)) } }
		if len(missing) > 0 { report_missing(ctx, tag.rhs[0], "tagged union", t, missing[:]) }
	}
	s.exhaustive = !has_default && len(covered) == len(t.variants) + (0 if t.no_nil else 1)
	append(out, s)
}

@(private)
check_return :: proc(ctx: ^Ctx, n: ^ast.Return_Stmt, out: ^[dynamic]^Stmt) {
	span := tree.node_span(ctx.file, n)
	if ctx.in_defer { err(ctx, n, "E0308", "cannot return from a `defer` statement", ""); return }
	s := new_clone(Stmt{kind = .Return, span = span})
	want := ctx.inst.type.result
	defer append(out, s)
	if len(n.results) == 0 {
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
	if len(n.results) == 1 && count > 1 {
		e := check_expr(ctx, n.results[0])
		if e.kind == .Invalid { return }
		if e.type != want { mismatch(ctx, e, want); return }
		s.x = e
		return
	}
	if len(n.results) != count {
		err(ctx, n, "E0308", fmt.aprintf("expected %d return value%s, found %d", count, "" if count == 1 else "s", len(n.results)), fmt.aprintf("procedure returns `%s`", want.name))
		return
	}
	list := make([]^Expr, count)
	for r, i in n.results {
		t := want.fields[i].type if want.kind == .Tuple else want
		list[i] = convert(ctx, check_expr(ctx, r, t), t)
	}
	s.rhs = list
}
