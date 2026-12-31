package sema

import "core:fmt"
import "core:odin/ast"
import "core:strings"
import "tree"

// One argument slot of a declared procedure, `$T: typeid` parameters included.
@(private)
Slot :: struct {
	node:    ^ast.Expr, // the name
	name:    string,
	binds:   string, // the `$T` this slot binds, or ""
	type:    ^ast.Expr,
	default: ^ast.Expr,
}

@(private)
Call_Arg :: struct {
	node:   ^ast.Expr, // without the mode
	mode:   Mode,
	span:   Span,
	is_ref: bool,      // spelled `&x`
}

// An argument's mode belongs to the whole argument, whose leftmost part shares its offset; noting
// the offset keeps that part from being mistaken for a stray annotation.

@(private)
call_arg :: proc(ctx: ^Ctx, n: ^ast.Expr) -> Call_Arg {
	a := Call_Arg{node = n, span = tree.node_span(ctx.file, n)}
	if m, ok := tree.mode_at(ctx.file, n); ok {
		a.mode = m.mode
		a.span.start = m.span.start
		ctx.file.annotations.arguments[n.pos.offset] = true
	} else if u, is_unary := n.derived.(^ast.Unary_Expr); is_unary && u.op.kind == .And {
		a.is_ref = true
	}
	return a
}

@(private)
check_call :: proc(ctx: ^Ctx, n: ^ast.Call_Expr, hint: ^Type) -> ^Expr {
	if n.ellipsis.kind != .Invalid { unsupported(ctx, n, "spreading a slice into arguments"); return bad(ctx, n) }
	if is_type(ctx, n.expr) {
		t := resolve_type(ctx, n.expr)
		if len(n.args) != 1 {
			if t.kind != .Invalid { err(ctx, n, "E0061", fmt.aprintf("conversion to `%s` takes one value", t.name), "") }
			return bad(ctx, n)
		}
		return check_cast(ctx, n, check_expr(ctx, n.args[0], t), t)
	}
	e := entity_of(ctx, n.expr)
	if e != nil && e.kind == .Builtin { return check_builtin(ctx, n, e, hint) }
	if e != nil && e.kind == .Proc {
		slots := slots_of(e.lit.type)
		bound := bind_arguments(ctx, n, e, slots)
		if bound == nil { return bad(ctx, n) }
		inst := e.inst
		if e.generic {
			inst = instantiate_proc(ctx, n, e, slots, bound)
			if inst == nil { return bad(ctx, n) }
		} else {
			resolve(ctx.c, e)
			inst = e.inst
		}
		if inst.is_foreign && !need_unsafe(ctx, n, fmt.aprintf("call to foreign procedure `%s`", e.name), "C code is outside the compiler's guarantees") { return bad(ctx, n) }
		callee := new_clone(Expr{kind = .Proc, type = inst.type, span = tree.node_span(ctx.file, n.expr), inst = inst})
		values: [dynamic]^ast.Expr
		// Procedures with equal signatures share one type, so names and defaults come from the declaration.
		params: [dynamic]Param
		for s, i in slots {
			if s.binds != "" { continue }
			p := inst.type.params[len(params)]
			p.default = s.default
			if s.node != nil { p.span = tree.node_span(e.ctx.file, s.node) }
			append(&params, p)
			append(&values, bound[i])
		}
		return finish_call(ctx, n, callee, params[:], values[:], e, inst.env)
	}
	callee := check_expr(ctx, n.expr)
	if callee.kind == .Invalid { return callee }
	if callee.type.kind != .Proc {
		err(ctx, n.expr, "E0618", fmt.aprintf("`%s` is not callable", callee.type.name), "not a procedure")
		return bad(ctx, n)
	}
	if len(n.args) != len(callee.type.params) {
		err(ctx, n, "E0061", fmt.aprintf("this procedure takes %d arguments, but %d were given", len(callee.type.params), len(n.args)), "")
		return bad(ctx, n)
	}
	return finish_call(ctx, n, callee, callee.type.params, n.args, nil, nil)
}

@(private)
finish_call :: proc(ctx: ^Ctx, n: ^ast.Call_Expr, callee: ^Expr, params: []Param, values: []^ast.Expr, e: ^Entity, env: map[string]^Type) -> ^Expr {
	args := make([]Arg, len(values))
	ok := true
	for p, i in params {
		if values[i] == nil {
			// A default value belongs to the callee's scope.
			dctx := new_clone(e.ctx^)
			dctx.env, dctx.inst, dctx.owner = env, ctx.inst, callee.inst.cname
			dctx.scope = new_clone(Scope{parent = e.ctx.scope, boundary = true})
			dctx.unsafe, dctx.loops = 0, nil
			v := convert(dctx, check_expr(dctx, p.default, p.type), p.type)
			args[i] = {expr = v, mode = p.mode, span = v.span}
		} else {
			args[i] = check_argument(ctx, p, call_arg(ctx, values[i]), e)
		}
		ok &&= args[i].expr.kind != .Invalid
	}
	if !ok { return bad(ctx, n) }
	return new_clone(Expr{kind = .Call, type = callee.type.result, span = tree.node_span(ctx.file, n), a = callee, args = args})
}

@(private)
mode_name :: proc(m: Mode) -> string {
	switch m {
	case .Inout: return "inout"
	case .Sink:  return "sink"
	case .In, .None:
	}
	return "in"
}

// Matches an argument's mode and type against a parameter.
@(private)
check_argument :: proc(ctx: ^Ctx, p: Param, a: Call_Arg, e: ^Entity) -> Arg {
	a := a
	wrong :: proc(ctx: ^Ctx, p: Param, a: Call_Arg, e: ^Entity, text, hint: string) -> Arg {
		d := error(ctx.c.sink, "E0308", a.span, text, fmt.aprintf("parameter is `%s`", mode_name(p.mode)))
		if e != nil { label(d, p.span, "parameter declared here") }
		help(d, hint)
		return {expr = new_clone(Expr{kind = .Invalid, type = t_invalid, span = a.span})}
	}
	// `&x` is accepted as another spelling of `inout x`.
	if a.is_ref && p.mode == .Inout {
		a.mode = .Inout
		a.node = a.node.derived.(^ast.Unary_Expr).expr
	}
	x := check_operand(ctx, a.node, p.type)
	if x.kind == .Invalid { return {expr = x} }
	name := describe(x)
	switch p.mode {
	case .Inout:
		if a.mode != .Inout { return wrong(ctx, p, a, e, "argument must be lent as `inout`", fmt.aprintf("write `inout %s`; the callee may modify it", name)) }
		if x.kind == .Slice && x.type.kind == .Slice {
			// `inout buf[:]` lends the elements exclusively.
			base_ok := is_exclusive_slice(x.a) if x.a.type.kind == .Slice else require_mutable(ctx, a.node, x.a, "E0596", "borrow as `inout`")
			if !base_ok {
				if x.a.type.kind == .Slice { error(ctx.c.sink, "E0596", a.span, "cannot lend a shared slice as `inout`", "a slice is a shared borrow of its elements") }
				return {expr = bad(ctx, a.node)}
			}
			x.flag = true
		} else {
			if !require_mutable(ctx, a.node, x, "E0596", "borrow as `inout`") { return {expr = bad(ctx, a.node)} }
			if x.type.kind == .Slice && !is_exclusive_slice(x) {
				help(error(ctx.c.sink, "E0596", a.span, "cannot lend a shared slice as `inout`", "a slice is a shared borrow of its elements"), "slice the owner in the call: `inout owner[:]`")
				return {expr = bad(ctx, a.node)}
			}
		}
		if x.type != p.type { return {expr = mismatch(ctx, x, p.type)} }
	case .Sink:
		if a.mode == .In || a.mode == .Inout { return wrong(ctx, p, a, e, "argument must be given away as `sink`", fmt.aprintf("write `sink %s`; the callee takes ownership", name)) }
		if a.mode == .None && is_place(x) && needs_drop(x.type) { return wrong(ctx, p, a, e, fmt.aprintf("moving `%s` into this call must be explicit", name), fmt.aprintf("write `sink %s`; it cannot be used afterwards", name)) }
		x = convert(ctx, x, p.type)
	case .None, .In:
		if a.mode == .Inout || a.mode == .Sink { return wrong(ctx, p, a, e, fmt.aprintf("argument is passed as `%s`, but the callee only borrows it", mode_name(a.mode)), fmt.aprintf("write `in %s`", name)) }
		x = convert(ctx, x, p.type)
		return {expr = x, mode = a.mode, span = a.span}
	}
	return {expr = x, mode = p.mode, span = a.span}
}

@(private)
slots_of :: proc(t: ^ast.Proc_Type) -> []Slot {
	out: [dynamic]Slot
	if t.params == nil { return nil }
	for f in t.params.list {
		if len(f.names) == 0 { append(&out, Slot{type = f.type, default = f.default_value}) }
		for name in f.names {
			s := Slot{node = name, type = f.type, default = f.default_value}
			#partial switch x in name.derived {
			case ^ast.Ident: s.name = x.name
			case ^ast.Poly_Type: s.name = x.type.name; s.binds = x.type.name
			}
			append(&out, s)
		}
	}
	return out[:]
}

@(private)
bind_arguments :: proc(ctx: ^Ctx, n: ^ast.Call_Expr, e: ^Entity, slots: []Slot) -> []^ast.Expr {
	out := make([]^ast.Expr, len(slots)+1)
	wrong_count :: proc(ctx: ^Ctx, n: ^ast.Call_Expr, e: ^Entity, want: int) {
		label(err(ctx, n, "E0061", fmt.aprintf("`%s` takes %d argument%s, but %d %s given", e.name, want, "" if want == 1 else "s", len(n.args), "was" if len(n.args) == 1 else "were"), ""), e.span, "declared here")
	}
	next := 0
	for arg in n.args {
		if fv, named := arg.derived.(^ast.Field_Value); named {
			id, _ := fv.field.derived.(^ast.Ident)
			at := -1
			for s, i in slots { if id != nil && s.name == id.name { at = i } }
			if at < 0 || out[at] != nil {
				err(ctx, fv.field, "E0061", fmt.aprintf("`%s` has no such parameter, or it was given twice", e.name), "")
				return nil
			}
			out[at] = fv.value
			continue
		}
		if next >= len(slots) {
			wrong_count(ctx, n, e, len(slots))
			return nil
		}
		out[next] = arg
		next += 1
	}
	for s, i in slots {
		if out[i] == nil && s.default == nil {
			wrong_count(ctx, n, e, len(slots))
			return nil
		}
	}
	return out
}

// Generics: one checked instance per distinct set of type arguments.

@(private)
instantiate_proc :: proc(ctx: ^Ctx, n: ^ast.Call_Expr, e: ^Entity, slots: []Slot, bound: []^ast.Expr) -> ^Proc_Inst {
	env: map[string]^Type
	for k, v in e.ctx.env { env[k] = v }
	order: [dynamic]string
	for s, i in slots {
		if s.binds != "" {
			is_typeid := false
			if s.type != nil { _, is_typeid = s.type.derived.(^ast.Typeid_Type) }
			if !is_typeid { unsupported(ctx, n, "compile-time value parameters"); return nil }
			t := resolve_type(ctx, bound[i])
			if t.kind == .Invalid { return nil }
			env[s.binds] = t
			append(&order, s.binds)
			continue
		}
		if s.type == nil || bound[i] == nil || !is_generic_type(s.type) { continue }
		a := call_arg(ctx, bound[i])
		node := a.node
		if a.is_ref && slot_mode(e.ctx, s) == .Inout { node = node.derived.(^ast.Unary_Expr).expr }
		x := check_operand(ctx, node, nil)
		if x.kind == .Invalid { return nil }
		if !infer(e.ctx, &env, &order, s.type, default_type(x.type)) {
			label(error(ctx.c.sink, "E0308", x.span, fmt.aprintf("argument of type `%s` does not match this generic parameter", x.type.name), "no `$T` makes the types equal"), tree.node_span(e.ctx.file, s.type), "parameter type")
			return nil
		}
	}
	types := make([]^Type, len(order))
	names := make([]string, len(order))
	for name, i in order {
		types[i] = env[name]
		names[i] = env[name].name
	}
	cname := bracket(e.cname, ..types)
	if inst, ok := ctx.c.instances[cname]; ok {
		use_inst(ctx, inst)
		return inst
	}
	depth := ctx.inst.depth+1 if ctx.inst != nil else 1
	if depth > MAX_GENERIC {
		label(err(ctx, n, "E0275", fmt.aprintf("more than %d instantiations of generic procedures lead to one another", MAX_GENERIC), "each needs yet another one"), e.span, fmt.aprintf("while instantiating `%s`", e.name))
		return nil
	}
	sctx := new_clone(e.ctx^)
	sctx.env = env
	before := error_count(ctx.c.sink)
	t := resolve_signature(sctx, e.lit.type)
	if error_count(ctx.c.sink) > before { return nil }
	inst := new_clone(Proc_Inst{entity = e, pkg = e.pkg, name = fmt.aprintf("%s(%s)", e.name, strings.join(names, ", ")), cname = cname, type = t, env = env, lit = e.lit, outer = e.ctx, span = e.span, generic = true, depth = depth})
	ctx.c.instances[cname] = inst
	use_inst(ctx, inst)
	return inst
}

// The mode a parameter is declared with, before or after its colon.
@(private)
slot_mode :: proc(ctx: ^Ctx, s: Slot) -> Mode {
	if s.type != nil { if a, ok := ctx.file.annotations.modes[s.type.pos.offset]; ok { return a.mode } }
	if s.node != nil { if a, ok := tree.mode_at(ctx.file, s.node); ok { return a.mode } }
	return .None
}

@(private)
is_generic_type :: proc(e: ^ast.Expr) -> bool {
	#partial switch x in e.derived {
	case ^ast.Poly_Type: return true
	case ^ast.Array_Type: return is_generic_type(x.elem)
	case ^ast.Dynamic_Array_Type: return is_generic_type(x.elem)
	case ^ast.Pointer_Type: return is_generic_type(x.elem)
	case ^ast.Multi_Pointer_Type: return is_generic_type(x.elem)
	case ^ast.Call_Expr: for a in x.args { if is_generic_type(a) { return true } }
	case ^ast.Proc_Type: return is_generic(x)
	}
	return false
}

// Matches the shape of a parameter type against an argument type, binding each `$T` it meets.
// Parts without a `$T` are not compared here; the ordinary argument check does that afterwards.
@(private)
infer :: proc(ctx: ^Ctx, env: ^map[string]^Type, order: ^[dynamic]string, pattern: ^ast.Expr, t: ^Type) -> bool {
	#partial switch p in pattern.derived {
	case ^ast.Poly_Type:
		if t.kind == .Invalid || t.kind == .Void || is_untyped(t) { return false }
		if old, ok := env[p.type.name]; ok { return old == t }
		env[p.type.name] = t
		append(order, p.type.name)
		return p.specialization == nil || infer(ctx, env, order, p.specialization, t)
	case ^ast.Array_Type:
		if p.len == nil { return t.kind == .Slice && infer(ctx, env, order, p.elem, t.elem) }
		return t.kind == .Array && infer(ctx, env, order, p.elem, t.elem)
	case ^ast.Dynamic_Array_Type: return t.kind == .Dynamic && infer(ctx, env, order, p.elem, t.elem)
	case ^ast.Pointer_Type:       return t.kind == .Pointer && infer(ctx, env, order, p.elem, t.elem)
	case ^ast.Multi_Pointer_Type: return t.kind == .Multi_Pointer && infer(ctx, env, order, p.elem, t.elem)
	case ^ast.Call_Expr:
		e := entity_of(ctx, p.expr, true)
		if e == nil || t.kind != .Struct || t.entity == nil || origin(t.entity) != origin(e) || len(t.args) != len(p.args) { return false }
		for a, i in p.args { if !infer(ctx, env, order, a, t.args[i]) { return false } }
	case ^ast.Proc_Type:
		slots := slots_of(p)
		if t.kind != .Proc || len(slots) != len(t.params) { return false }
		for s, i in slots { if s.type != nil && !infer(ctx, env, order, s.type, t.params[i].type) { return false } }
		if p.results != nil && len(p.results.list) == 1 { return infer(ctx, env, order, p.results.list[0].type, t.result) }
	}
	return true
}

@(private)
origin :: proc(e: ^Entity) -> ^Entity {
	e := e
	for { e = alias_of[e] or_break }
	return e
}

@(private)
instantiate_struct :: proc(ctx: ^Ctx, n: ^ast.Call_Expr, alias: ^Entity) -> ^Type {
	e := origin(alias)
	x := e.expr.derived.(^ast.Struct_Type)
	names: [dynamic]string
	for f in x.poly_params.list {
		for name in f.names {
			p, ok := name.derived.(^ast.Poly_Type)
			_, is_typeid := f.type.derived.(^ast.Typeid_Type)
			if !ok || !is_typeid { unsupported(ctx, n, "struct parameters other than `$T: typeid`"); return t_invalid }
			append(&names, p.type.name)
		}
	}
	if len(names) != len(n.args) {
		label(err(ctx, n, "E0107", fmt.aprintf("`%s` takes %d type arguments, but %d were given", e.name, len(names), len(n.args)), ""), e.span, "declared here")
		return t_invalid
	}
	env: map[string]^Type
	args := make([]^Type, len(names))
	shown := make([]string, len(names))
	for a, i in n.args {
		args[i] = resolve_type(ctx, a)
		if args[i].kind == .Invalid { return t_invalid }
		env[names[i]], shown[i] = args[i], args[i].name
	}
	cname := bracket(e.cname, ..args)
	if t, ok := interned[cname]; ok { return t }
	sctx := new_clone(e.ctx^)
	sctx.env = env
	// The instance shares the declaration's identity, so inference can recognise it.
	holder := new_clone(e^)
	alias_of[holder] = e
	if ctx.c.structs >= MAX_GENERIC {
		label(err(ctx, n, "E0275", fmt.aprintf("more than %d instantiations of parametric types lead to one another", MAX_GENERIC), "each needs yet another one"), e.span, fmt.aprintf("while instantiating `%s`", e.name))
		return t_invalid
	}
	ctx.c.structs += 1
	defer ctx.c.structs -= 1
	resolve_named_type(sctx, holder, e.expr, fmt.aprintf("%s(%s)", e.name, strings.join(shown, ", ")), cname, args)
	return holder.type
}

// Builtins.

@(private)
check_builtin :: proc(ctx: ^Ctx, n: ^ast.Call_Expr, e: ^Entity, hint: ^Type) -> ^Expr {
	span := tree.node_span(ctx.file, n)
	b := e.builtin
	count :: proc(ctx: ^Ctx, n: ^ast.Call_Expr, name: string, lo, hi: int) -> bool {
		if len(n.args) >= lo && len(n.args) <= hi { return true }
		err(ctx, n, "E0061", fmt.aprintf("wrong number of arguments to `%s`", name), fmt.aprintf("takes %d", lo) if lo == hi else fmt.aprintf("takes %d to %d", lo, hi))
		return false
	}
	for a in n.args { if _, named := a.derived.(^ast.Field_Value); named { unsupported(ctx, a, "named arguments to built-in procedures"); return bad(ctx, n) } }
	make_expr :: proc(b: Builtin, t: ^Type, span: Span, args: ..Arg) -> ^Expr {
		list := make([]Arg, len(args))
		copy(list, args)
		return new_clone(Expr{kind = .Builtin, builtin = b, type = t, span = span, args = list})
	}
	borrow :: proc(ctx: ^Ctx, n: ^ast.Expr) -> Arg {
		a := call_arg(ctx, n)
		x := check_operand(ctx, a.node, nil)
		if x.kind != .Invalid && a.mode != .None && a.mode != .In {
			error(ctx.c.sink, "E0308", a.span, fmt.aprintf("argument is passed as `%s`, but it is only read here", mode_name(a.mode)), "expected `in`")
			x = bad(ctx, n)
		}
		return {expr = x, mode = a.mode, span = a.span}
	}
	// The receiver of append, pop and clear.
	receiver :: proc(ctx: ^Ctx, n: ^ast.Expr, name: string) -> Arg {
		a := call_arg(ctx, n)
		if a.is_ref { a.mode, a.node = .Inout, a.node.derived.(^ast.Unary_Expr).expr }
		x := check_operand(ctx, a.node, nil)
		if x.kind == .Invalid { return {expr = x} }
		if a.mode != .Inout {
			help(error(ctx.c.sink, "E0308", a.span, fmt.aprintf("`%s` modifies its first argument", name), "parameter is `inout`"), fmt.aprintf("write `inout %s`", describe(x)))
			return {expr = bad(ctx, n)}
		}
		if x.type.kind != .Dynamic {
			error(ctx.c.sink, "E0308", x.span, fmt.aprintf("`%s` needs a `[dynamic]` array, found `%s`", name, x.type.name), "not a dynamic array")
			return {expr = bad(ctx, n)}
		}
		if !require_mutable(ctx, a.node, x, "E0596", "borrow as `inout`") { return {expr = bad(ctx, n)} }
		return {expr = x, mode = .Inout, span = a.span}
	}

	#partial switch b {
	case .Len, .Cap:
		if !count(ctx, n, e.name, 1, 1) { return bad(ctx, n) }
		a := borrow(ctx, n.args[0])
		if a.expr.kind == .Invalid { return a.expr }
		if a.expr.type.kind == .Array { return new_clone(Expr{kind = .Const_Int, type = t_int, span = span, int_val = i128(a.expr.type.count)}) }
		if a.expr.kind == .Const_String && b == .Len { return new_clone(Expr{kind = .Const_Int, type = t_int, span = span, int_val = i128(len(a.expr.str_val))}) }
		#partial switch a.expr.type.kind {
		case .Dynamic: return make_expr(b, t_int, span, a)
		case .Slice, .String: if b == .Len { return make_expr(b, t_int, span, a) }
		}
		err(ctx, n, "E0308", fmt.aprintf("`%s` does not apply to `%s`", e.name, a.expr.type.name), "")
	case .Append:
		if !count(ctx, n, e.name, 2, 1<<20) { return bad(ctx, n) }
		args := make([]Arg, len(n.args))
		args[0] = receiver(ctx, n.args[0], e.name)
		if args[0].expr.kind == .Invalid { return args[0].expr }
		for i in 1..<len(n.args) {
			args[i] = check_argument(ctx, Param{type = args[0].expr.type.elem, mode = .Sink}, call_arg(ctx, n.args[i]), nil)
			if args[i].expr.kind == .Invalid { return args[i].expr }
		}
		return make_expr(b, t_void, span, ..args)
	case .Pop, .Clear:
		if !count(ctx, n, e.name, 1, 1) { return bad(ctx, n) }
		a := receiver(ctx, n.args[0], e.name)
		if a.expr.kind == .Invalid { return a.expr }
		return make_expr(b, a.expr.type.elem if b == .Pop else t_void, span, a)
	case .Clone:
		if !count(ctx, n, e.name, 1, 1) { return bad(ctx, n) }
		a := borrow(ctx, n.args[0])
		if a.expr.kind == .Invalid { return a.expr }
		if a.expr.type.kind != .Dynamic && a.expr.type.kind != .Slice || needs_drop(a.expr.type.elem) {
			err(ctx, n, "E0308", fmt.aprintf("`clone` does not apply to `%s`", a.expr.type.name), "needs an array or slice of plain values")
			return bad(ctx, n)
		}
		return make_expr(b, dynamic_of(a.expr.type.elem), span, a)
	case .Make:
		if !count(ctx, n, e.name, 1, 3) { return bad(ctx, n) }
		t := resolve_type(ctx, n.args[0])
		if t.kind == .Invalid { return bad(ctx, n) }
		if t.kind != .Dynamic {
			help(err(ctx, n, "E0308", fmt.aprintf("`make` cannot create `%s`", t.name), "slices borrow; they never own memory" if t.kind == .Slice else ""), "use `make([dynamic]T, len)`, which owns its elements")
			return bad(ctx, n)
		}
		args: [dynamic]Arg
		for a in n.args[1:] {
			v := check_index_value(ctx, a)
			if v.kind == .Invalid { return v }
			append(&args, Arg{expr = v, span = v.span})
		}
		return make_expr(b, t, span, ..args[:])
	case .New:
		if !need_unsafe(ctx, n, "`new`", "returns an owning raw pointer that nothing will free") || !count(ctx, n, e.name, 1, 1) { return bad(ctx, n) }
		t := resolve_type(ctx, n.args[0])
		return make_expr(b, pointer_to(t), span) if t.kind != .Invalid else bad(ctx, n)
	case .Delete, .Free:
		if !count(ctx, n, e.name, 1, 1) { return bad(ctx, n) }
		a := call_arg(ctx, n.args[0])
		x := check_operand(ctx, a.node, nil)
		if ctx.unsafe == 0 {
			d := err(ctx, n, "E0133", "manual deallocation is forbidden in safe code", fmt.aprintf("`%s` requires an `unsafe` block", e.name))
			help(d, "remove this call: owned values are freed automatically when their scope ends")
			return bad(ctx, n)
		}
		if x.kind == .Invalid { return x }
		if b == .Delete && x.type.kind != .Dynamic || b == .Free && x.type.kind != .Pointer && x.type.kind != .Rawptr {
			err(ctx, n, "E0308", fmt.aprintf("`%s` does not apply to `%s`", e.name, x.type.name), "")
			return bad(ctx, n)
		}
		return make_expr(b, t_void, span, Arg{expr = x, mode = .Sink, span = a.span})
	case .Raw_Data:
		if !need_unsafe(ctx, n, "`raw_data`", "returns an untracked pointer") || !count(ctx, n, e.name, 1, 1) { return bad(ctx, n) }
		a := borrow(ctx, n.args[0])
		if a.expr.kind == .Invalid { return a.expr }
		#partial switch a.expr.type.kind {
		case .Slice, .Dynamic: return make_expr(b, multi_pointer_to(a.expr.type.elem), span, a)
		case .String: return make_expr(b, multi_pointer_to(t_u8), span, a)
		}
		err(ctx, n, "E0308", fmt.aprintf("`raw_data` does not apply to `%s`", a.expr.type.name), "")
	case .Assert:
		if !count(ctx, n, e.name, 1, 2) { return bad(ctx, n) }
		cond := check_condition(ctx, n.args[0])
		msg := convert(ctx, check_expr(ctx, n.args[1], t_string), t_string) if len(n.args) > 1 else new_clone(Expr{kind = .Const_String, type = t_string, span = span})
		if cond.kind == .Invalid || msg.kind == .Invalid { return bad(ctx, n) }
		return make_expr(b, t_void, span, Arg{expr = cond}, Arg{expr = msg})
	case .Panic:
		if !count(ctx, n, e.name, 1, 1) { return bad(ctx, n) }
		msg := convert(ctx, check_expr(ctx, n.args[0], t_string), t_string)
		return make_expr(b, t_void, span, Arg{expr = msg}) if msg.kind != .Invalid else msg
	case .Exit:
		if !count(ctx, n, e.name, 1, 1) { return bad(ctx, n) }
		code := convert(ctx, check_expr(ctx, n.args[0], t_int), t_int)
		return make_expr(b, t_void, span, Arg{expr = code}) if code.kind != .Invalid else code
	case .Min, .Max, .Abs:
		if b != .Abs && len(n.args) == 1 && is_type(ctx, n.args[0]) {
			t := resolve_type(ctx, n.args[0])
			if t.kind == .Int {
				lo, hi := int_range(t)
				return new_clone(Expr{kind = .Const_Int, type = t, span = span, int_val = lo if b == .Min else hi})
			}
			if t.kind != .Invalid { err(ctx, n, "E0308", fmt.aprintf("`%s` of type `%s`", e.name, t.name), "expected an integer type") }
			return bad(ctx, n)
		}
		if !count(ctx, n, e.name, 1 if b == .Abs else 2, 1 if b == .Abs else 2) { return bad(ctx, n) }
		x := check_expr(ctx, n.args[0], hint)
		y := check_expr(ctx, n.args[1], hint) if b != .Abs else x
		t := unify_operands(ctx, n, &x, &y)
		if t.kind == .Invalid { return bad(ctx, n) }
		constant := (x.kind == .Const_Int || x.kind == .Const_Float) && x.kind == y.kind
		if is_untyped(t) && !constant {
			t = default_type(t)
			x, y = convert(ctx, x, t), convert(ctx, y, t)
		}
		if !is_numeric(t) {
			err(ctx, n, "E0308", fmt.aprintf("`%s` does not apply to `%s`", e.name, t.name), "expected numbers")
			return bad(ctx, n)
		}
		if x.kind == .Const_Int && y.kind == .Const_Int {
			out := new_clone(x^)
			out.span = span
			#partial switch b {
			case .Min: out.int_val = min(x.int_val, y.int_val)
			case .Max: out.int_val = max(x.int_val, y.int_val)
			case .Abs: out.int_val = abs(x.int_val)
			}
			if is_untyped(t) || fits(out.int_val, t) { return out }
		} else if constant {
			out := new_clone(x^)
			out.span = span
			#partial switch b {
			case .Min: out.flt_val = min(x.flt_val, y.flt_val)
			case .Max: out.flt_val = max(x.flt_val, y.flt_val)
			case .Abs: out.flt_val = abs(x.flt_val)
			}
			return out
		}
		return make_expr(b, t, span, Arg{expr = x}, Arg{expr = y}) if b != .Abs else make_expr(b, t, span, Arg{expr = x})
	case .Print: return check_print(ctx, n, e.name)
	case .Spawn: return check_spawn(ctx, n)
	case .Join:
		if !count(ctx, n, e.name, 1, 1) { return bad(ctx, n) }
		a := check_argument(ctx, Param{type = t_thread, mode = .Sink}, call_arg(ctx, n.args[0]), nil)
		return make_expr(b, t_void, span, a) if a.expr.kind != .Invalid else a.expr
	}
	return bad(ctx, n)
}

@(private)
check_print :: proc(ctx: ^Ctx, n: ^ast.Call_Expr, name: string) -> ^Expr {
	args: [dynamic]Arg
	piece :: proc(ctx: ^Ctx, args: ^[dynamic]Arg, text: string, span: Span) {
		if text != "" { append(args, Arg{expr = new_clone(Expr{kind = .Const_String, type = t_string, span = span, str_val = text})}) }
	}
	value :: proc(ctx: ^Ctx, args: ^[dynamic]Arg, n: ^ast.Expr, verb: u8 = 'v') -> bool {
		a := call_arg(ctx, n)
		x := check_operand(ctx, a.node, nil)
		if x.kind == .Invalid { return false }
		if a.mode != .None && a.mode != .In {
			error(ctx.c.sink, "E0308", a.span, "printing only reads its arguments", "expected `in`")
			return false
		}
		if x.type.kind == .Void || x.type.kind == .Untyped_Nil || x.type.kind == .Untyped_Zero || x.type.kind == .Tuple {
			err(ctx, n, "E0308", fmt.aprintf("cannot print a value of type `%s`", x.type.name), "")
			return false
		}
		x = convert(ctx, x, default_type(x.type))
		if x.kind == .Invalid { return false }
		if x.kind != .Const_String && has_cstring(x.type) && !need_unsafe(ctx, n, "printing a `cstring`", "reads memory until it finds a zero byte") { return false }
		t := x.type.kind
		ok := true
		switch verb {
		case 'd': ok = t == .Int || t == .Rune || t == .Enum
		case 'c': ok = t == .Int || t == .Rune
		case 's': ok = t == .String || t == .Cstring
		case 'f': ok = t == .Float
		case 't': ok = t == .Bool
		}
		if !ok {
			help(err(ctx, n, "E0658", fmt.aprintf("printing `%s` with `%%%c`: not supported by Safe Odin yet", x.type.name, rune(verb)), "unsupported"), "use `%v`")
			return false
		}
		append(args, Arg{expr = x, mode = a.mode, span = a.span, verb = verb})
		return true
	}
	span := tree.node_span(ctx.file, n)
	formatted := strings.contains(name, "printf")
	if formatted {
		format := check_expr(ctx, n.args[0], t_string) if len(n.args) > 0 else bad(ctx, n)
		if format.kind != .Const_String {
			if format.kind != .Invalid || len(n.args) == 0 { err(ctx, n, "E0308", "the format must be a constant string", "needed to check the arguments") }
			return bad(ctx, n)
		}
		next, start := 1, 0
		s := format.str_val
		for i := 0; i < len(s); i += 1 {
			if s[i] != '%' { continue }
			piece(ctx, &args, s[start:i], format.span)
			i += 1
			start = i+1
			verb := s[i] if i < len(s) else 0
			switch verb {
			case '%': piece(ctx, &args, "%", format.span)
			case 'v', 'd', 's', 'f', 't', 'c':
				if next >= len(n.args) {
					err(ctx, n, "E0061", "the format names more values than were given", "missing argument")
					return bad(ctx, n)
				}
				if !value(ctx, &args, n.args[next], verb) { return bad(ctx, n) }
				next += 1
			case:
				unsupported(ctx, n.args[0], "this format verb")
				return bad(ctx, n)
			}
		}
		if start <= len(s) { piece(ctx, &args, s[start:], format.span) }
		if next < len(n.args) {
			err(ctx, n.args[next], "E0061", "argument is not used by the format", "extra argument")
			return bad(ctx, n)
		}
	} else {
		for a in n.args { if !value(ctx, &args, a) { return bad(ctx, n) } }
	}
	line := strings.has_suffix(name, "ln")
	return new_clone(Expr{kind = .Builtin, builtin = .Print, type = t_void, span = span, args = args[:], flag = name[0] == 'e', spaced = !formatted, index = 1 if line else 0})
}

// `thread.spawn(entry, args...)`: everything handed over must be owned by, or copied into, the new thread.
@(private)
check_spawn :: proc(ctx: ^Ctx, n: ^ast.Call_Expr) -> ^Expr {
	if len(n.args) == 0 {
		err(ctx, n, "E0061", "`spawn` needs a procedure to run", "")
		return bad(ctx, n)
	}
	entry := check_expr(ctx, n.args[0])
	if entry.kind == .Invalid { return entry }
	if entry.type.kind != .Proc || entry.type.result.kind != .Void {
		err(ctx, n.args[0], "E0308", fmt.aprintf("a thread runs a procedure without results, found `%s`", entry.type.name), "")
		return bad(ctx, n)
	}
	if len(entry.type.params) != len(n.args)-1 {
		err(ctx, n, "E0061", fmt.aprintf("the thread's procedure takes %d arguments, but %d were given", len(entry.type.params), len(n.args)-1), "")
		return bad(ctx, n)
	}
	args := make([]Arg, len(n.args))
	args[0] = {expr = entry, span = entry.span}
	reject :: proc(ctx: ^Ctx, p: Param, a: Call_Arg, message, why: string) -> ^Expr {
		d := error(ctx.c.sink, "E0277", a.span, message, why)
		label(d, p.span, "handed to the new thread here")
		help(d, "move an owned value with `sink`, or pass a copy; share results by joining the thread")
		return new_clone(Expr{kind = .Invalid, type = t_invalid, span = a.span})
	}
	for p, i in entry.type.params {
		a := call_arg(ctx, n.args[i+1])
		if a.mode == .Inout || a.is_ref || p.mode == .Inout {
			return reject(ctx, p, a, "unsynchronized cross-thread access: `inout` state cannot be shared with a thread", "the spawning thread could access it at the same time")
		}
		if !is_send(p.type) {
			return reject(ctx, p, a, fmt.aprintf("`%s` cannot be sent to another thread", p.type.name), "borrows and raw pointers are not `Send`")
		}
		if a.mode == .In || p.mode != .Sink && !is_scalar(p.type) {
			return reject(ctx, p, a, "unsynchronized cross-thread access: a borrow cannot be shared with a thread", "the borrow could outlive its owner")
		}
		args[i+1] = check_argument(ctx, p, a, nil)
		args[i+1].mode = .Sink
		if args[i+1].expr.kind == .Invalid { return args[i+1].expr }
	}
	return new_clone(Expr{kind = .Builtin, builtin = .Spawn, type = t_thread, span = tree.node_span(ctx.file, n), args = args})
}
