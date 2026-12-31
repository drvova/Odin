package sema

import "core:fmt"
import "core:strings"
import "tree"

// One argument slot of a declared procedure, `$T: typeid` parameters included.
@(private)
Slot :: struct {
	node:    Node_Id, // the name
	name:    string,
	binds:   string, // the `$T` this slot binds, or ""
	type:    Node_Id, // its mode aside
	default: Node_Id,
}

@(private)
Call_Arg :: struct {
	node:   Node_Id, // without the mode
	mode:   Mode,
	span:   Span,
	is_ref: bool,      // spelled `&x`
}

// An argument's mode belongs to the whole argument, whose leftmost part shares its offset; noting
// the offset keeps that part from being mistaken for a stray annotation.

@(private)
call_arg :: proc(ctx: ^Ctx, n: Node_Id) -> Call_Arg {
	a := Call_Arg{node = n, span = span_of(ctx, n)}
	if m, ok := tree.mode_at(ctx.file, n); ok {
		a.mode = m.mode
		ctx.file.annotations.arguments[a.span.start] = true
		a.span.start = m.span.start
	} else if u, is_unary := data(ctx, n).(tree.Unary_Expr); is_unary && u.op == .And {
		a.is_ref = true
	}
	return a
}

@(private)
check_call :: proc(ctx: ^Ctx, n: Node_Id, call: tree.Call_Expr, hint: ^Type) -> ^Expr {
	given := nodes(ctx, call.args)
	if call.spread { unsupported(ctx, n, "spreading a slice into arguments"); return bad(ctx, n) }
	if is_type(ctx, call.expr) {
		t := resolve_type(ctx, call.expr)
		if len(given) != 1 {
			if t.kind != .Invalid { err(ctx, n, "E0061", fmt.aprintf("conversion to `%s` takes one value", t.name), "") }
			return bad(ctx, n)
		}
		a := call_arg(ctx, given[0])
		x := check_operand(ctx, a.node, t)
		if x.kind == .Invalid { return x }
		// Between `String` and `[dynamic]u8` the memory changes hands; every other conversion only reads.
		moves := needs_drop(x.type) && needs_drop(t)
		if a.mode == .Inout || a.mode != .None && moves != (a.mode == .Sink) {
			error(ctx.c.sink, "E0308", a.span, fmt.aprintf("argument is passed as `%s`, but this conversion %s", mode_name(a.mode), "takes it over" if moves else "only reads it"), "wrong mode")
			return bad(ctx, n)
		}
		if moves && a.mode == .None && is_place(x) && x.type != t {
			help(error(ctx.c.sink, "E0308", a.span, fmt.aprintf("moving `%s` into this conversion must be explicit", describe(x)), "gives its memory away"), ctx.c.sink, fmt.aprintf("write `sink %s`; it cannot be used afterwards", describe(x)))
			return bad(ctx, n)
		}
		return check_cast(ctx, n, x, t)
	}
	e := entity_of(ctx, call.expr)
	if e != nil && e.kind == .Builtin { return check_builtin(ctx, n, given, e, hint) }
	if e != nil && e.kind == .Proc {
		slots := slots_of(e.ctx, signature(e.ctx, e.lit))
		bound := bind_arguments(ctx, n, given, e, slots)
		if bound == nil { return bad(ctx, n) }
		inst := e.inst
		if e.generic {
			inst = instantiate_proc(ctx, n, e, slots, bound)
			if inst == nil { return bad(ctx, n) }
		} else {
			resolve(ctx.c, e)
			inst = e.inst
			if inst == nil { return bad(ctx, n) } // its signature depends on this very call
		}
		if inst.is_foreign && !need_unsafe(ctx, n, fmt.aprintf("call to foreign procedure `%s`", e.name), "C code is outside the compiler's guarantees") { return bad(ctx, n) }
		callee := new_clone(Expr{kind = .Proc, type = inst.type, span = span_of(ctx, call.expr), inst = inst})
		values: [dynamic]Node_Id
		// Procedures with equal signatures share one type, so names and defaults come from the declaration.
		params: [dynamic]Param
		for s, i in slots {
			if s.binds != "" { continue }
			p := inst.type.params[len(params)]
			p.default = s.default
			if s.node != 0 { p.span = span_of(e.ctx, s.node) }
			append(&params, p)
			append(&values, bound[i])
		}
		return finish_call(ctx, n, callee, params[:], values[:], e, inst.env)
	}
	callee := check_expr(ctx, call.expr)
	if callee.kind == .Invalid { return callee }
	if callee.type.kind != .Proc {
		err(ctx, call.expr, "E0618", fmt.aprintf("`%s` is not callable", callee.type.name), "not a procedure")
		return bad(ctx, n)
	}
	if len(given) != len(callee.type.params) {
		err(ctx, n, "E0061", fmt.aprintf("this procedure takes %d arguments, but %d were given", len(callee.type.params), len(given)), "")
		return bad(ctx, n)
	}
	return finish_call(ctx, n, callee, callee.type.params, given, nil, nil)
}

@(private)
finish_call :: proc(ctx: ^Ctx, n: Node_Id, callee: ^Expr, params: []Param, values: []Node_Id, e: ^Entity, env: map[string]^Type) -> ^Expr {
	args := make([]Arg, len(values))
	ok := true
	for p, i in params {
		if values[i] == 0 {
			if !e.generic {
				check_defaults(e)
				if callee.inst.defaults == .Bad { return bad(ctx, n) }
			}
			v := default_value(ctx.defaulting, ctx.inst, callee.inst, e.ctx, env, p, i)
			args[i] = {expr = v, mode = p.mode, span = v.span}
		} else {
			args[i] = check_argument(ctx, p, call_arg(ctx, values[i]), e)
		}
		ok &&= args[i].expr.kind != .Invalid
	}
	if !ok { return bad(ctx, n) }
	return new_clone(Expr{kind = .Call, type = callee.type.result, span = span_of(ctx, n), a = callee, args = args})
}

// A default value belongs to the scope of the procedure `of` that declares it, and is computed in `user`.
@(private)
default_value :: proc(outer: ^Defaulting, user, of: ^Proc_Inst, home: ^Ctx, env: map[string]^Type, p: Param, index: int) -> ^Expr {
	ctx := new_clone(home^)
	ctx.env, ctx.inst, ctx.owner = env, user, of.cname
	ctx.scope = new_clone(Scope{parent = home.scope, boundary = true})
	ctx.unsafe, ctx.loops = 0, nil
	for d := outer; d != nil; d = d.outer {
		if d.inst != of || d.index != index { continue }
		err(ctx, p.default, "E0391", fmt.aprintf("the default value of `%s` is defined in terms of itself", p.name), "cycle")
		return bad(ctx, p.default)
	}
	ctx.defaulting = new_clone(Defaulting{inst = of, index = index, outer = outer, count = outer.count if outer != nil else new(int)})
	ctx.defaulting.count^ += 1
	if n := ctx.defaulting.count^; n > MAX_DEFAULTS {
		if n == MAX_DEFAULTS+1 { err(ctx, p.default, "E0275", fmt.aprintf("one call leads to more than %d default values", MAX_DEFAULTS), "needs yet another one") }
		return bad(ctx, p.default)
	}
	x := convert(ctx, check_expr(ctx, p.default, p.type), p.type)
	return x if p.mode != .Inout || can_lend(ctx, p.default, x) else bad(ctx, p.default)
}

// Whether a default value may be written to: a value made for the call may, others as if they were passed.
@(private)
can_lend :: proc(ctx: ^Ctx, n: Node_Id, x: ^Expr) -> bool {
	if x.kind == .Invalid || x.kind == .Zero { return true }
	if x.type.kind != .Slice { return !is_place(x) || require_mutable(ctx, n, x, "E0596", "borrow as `inout`") }
	if x.kind == .Slice && x.a.type.kind != .Slice {
		if !require_mutable(ctx, n, x.a, "E0596", "borrow as `inout`") { return false }
		x.flag = true
		return true
	}
	err(ctx, n, "E0596", "cannot lend a shared slice as `inout`", "a slice is a shared borrow of its elements")
	return false
}

// Checks the default values of a procedure that is not generic, whether or not a call uses them.
@(private)
check_defaults :: proc(e: ^Entity) {
	if e.inst.defaults != .Unchecked { return }
	e.inst.defaults = .Checked
	for s, i in slots_of(e.ctx, signature(e.ctx, e.lit)) {
		if s.default == 0 || i >= len(e.inst.type.params) { continue }
		p := e.inst.type.params[i]
		p.name, p.default = s.name, s.default
		if p.type.kind == .Invalid || default_value(nil, e.inst, e.inst, e.ctx, nil, p, i).kind == .Invalid { e.inst.defaults = .Bad }
	}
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
		if e != nil { label(d, ctx.c.sink, p.span, "parameter declared here") }
		help(d, ctx.c.sink, hint)
		return {expr = new_clone(Expr{kind = .Invalid, type = t_invalid, span = a.span})}
	}
	// `&x` is accepted as another spelling of `inout x`.
	if a.is_ref && p.mode == .Inout {
		a.mode = .Inout
		a.node = data(ctx, a.node).(tree.Unary_Expr).expr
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
				help(error(ctx.c.sink, "E0596", a.span, "cannot lend a shared slice as `inout`", "a slice is a shared borrow of its elements"), ctx.c.sink, "slice the owner in the call: `inout owner[:]`")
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
slots_of :: proc(ctx: ^Ctx, t: tree.Proc_Type) -> []Slot {
	out: [dynamic]Slot
	for id in nodes(ctx, t.params) {
		f := data(ctx, id).(tree.Field)
		if f.names.count == 0 { append(&out, Slot{type = f.type, default = f.default_value}) }
		for name in nodes(ctx, f.names) {
			s := Slot{node = name, type = f.type, default = f.default_value}
			#partial switch x in data(ctx, name) {
			case tree.Ident: s.name = x.name
			case tree.Poly_Type: s.name, s.binds = x.name, x.name
			}
			append(&out, s)
		}
	}
	return out[:]
}

@(private)
bind_arguments :: proc(ctx: ^Ctx, n: Node_Id, given: []Node_Id, e: ^Entity, slots: []Slot) -> []Node_Id {
	out := make([]Node_Id, len(slots)+1)
	wrong_count :: proc(ctx: ^Ctx, n: Node_Id, given: []Node_Id, e: ^Entity, want: int) {
		label(err(ctx, n, "E0061", fmt.aprintf("`%s` takes %d argument%s, but %d %s given", e.name, want, "" if want == 1 else "s", len(given), "was" if len(given) == 1 else "were"), ""), ctx.c.sink, e.span, "declared here")
	}
	next := 0
	for arg in given {
		if fv, named := data(ctx, arg).(tree.Field_Value); named {
			name := name_of(ctx, fv.field)
			at := -1
			for s, i in slots { if name != "" && s.name == name { at = i } }
			if at < 0 || out[at] != 0 {
				err(ctx, fv.field, "E0061", fmt.aprintf("`%s` has no such parameter, or it was given twice", e.name), "")
				return nil
			}
			out[at] = fv.value
			continue
		}
		if next >= len(slots) {
			wrong_count(ctx, n, given, e, len(slots))
			return nil
		}
		out[next] = arg
		next += 1
	}
	for s, i in slots {
		if out[i] == 0 && s.default == 0 {
			wrong_count(ctx, n, given, e, len(slots))
			return nil
		}
	}
	return out
}

// Generics: one checked instance per distinct set of type arguments.

@(private)
instantiate_proc :: proc(ctx: ^Ctx, n: Node_Id, e: ^Entity, slots: []Slot, bound: []Node_Id) -> ^Proc_Inst {
	env: map[string]^Type
	for k, v in e.ctx.env { env[k] = v }
	order: [dynamic]string
	for s, i in slots {
		if s.binds != "" {
			_, is_typeid := data(e.ctx, s.type).(tree.Typeid_Type)
			if !is_typeid { unsupported(ctx, n, "compile-time value parameters"); return nil }
			t := resolve_type(ctx, bound[i])
			if t.kind == .Invalid { return nil }
			env[s.binds] = t
			append(&order, s.binds)
			continue
		}
		if s.type == 0 || bound[i] == 0 || !is_generic_type(e.ctx, s.type) { continue }
		a := call_arg(ctx, bound[i])
		node := a.node
		if a.is_ref && slot_mode(e.ctx, s) == .Inout { node = data(ctx, node).(tree.Unary_Expr).expr }
		x := check_operand(ctx, node, nil)
		if x.kind == .Invalid { return nil }
		if !infer(e.ctx, &env, &order, s.type, default_type(x.type), false) {
			label(error(ctx.c.sink, "E0308", x.span, fmt.aprintf("argument of type `%s` does not match this generic parameter", x.type.name), "no `$T` makes the types equal"), ctx.c.sink, span_of(e.ctx, s.type), "parameter type")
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
		label(err(ctx, n, "E0275", fmt.aprintf("more than %d instantiations of generic procedures lead to one another", MAX_GENERIC), "each needs yet another one"), ctx.c.sink, e.span, fmt.aprintf("while instantiating `%s`", e.name))
		return nil
	}
	sctx := new_clone(e.ctx^)
	sctx.env = env
	before := error_count(ctx.c.sink^)
	t := resolve_signature(sctx, e.lit.type, signature(sctx, e.lit))
	if error_count(ctx.c.sink^) > before { return nil }
	inst := new_clone(Proc_Inst{entity = e, pkg = e.pkg, name = fmt.aprintf("%s(%s)", e.name, strings.join(names, ", ")), cname = cname, type = t, env = env, lit = e.lit, outer = e.ctx, span = e.span, generic = true, depth = depth})
	ctx.c.instances[cname] = inst
	use_inst(ctx, inst)
	return inst
}

// The mode a parameter is declared with, before or after its colon.
@(private)
slot_mode :: proc(ctx: ^Ctx, s: Slot) -> Mode {
	if s.type != 0 { if a, ok := tree.mode_at(ctx.file, s.type); ok { return a.mode } }
	if s.node != 0 { if a, ok := tree.mode_at(ctx.file, s.node); ok { return a.mode } }
	return .None
}

@(private)
is_generic_type :: proc(ctx: ^Ctx, e: Node_Id) -> bool {
	#partial switch x in data(ctx, e) {
	case tree.Poly_Type: return true
	case tree.Array_Type: return is_generic_type(ctx, x.elem)
	case tree.Dynamic_Array_Type: return is_generic_type(ctx, x.elem)
	case tree.Map_Type: return is_generic_type(ctx, x.key) || is_generic_type(ctx, x.value)
	case tree.Pointer_Type: return is_generic_type(ctx, x.elem)
	case tree.Multi_Pointer_Type: return is_generic_type(ctx, x.elem)
	case tree.Call_Expr: for a in nodes(ctx, x.args) { if is_generic_type(ctx, a) { return true } }
	case tree.Proc_Type: return is_generic(ctx, x)
	}
	return false
}

// Matches the shape of a parameter type against an argument type, binding each `$T` it meets.
// Parts without a `$T` are compared if `exact`, as the shape in `$T/shape` has to be: the ordinary
// argument check, which does it for the others afterwards, only sees the bound `T` then.
@(private)
infer :: proc(ctx: ^Ctx, env: ^map[string]^Type, order: ^[dynamic]string, pattern: Node_Id, t: ^Type, exact: bool) -> bool {
	if exact && !is_generic_type(ctx, pattern) { return resolve_type(ctx, pattern) == t }
	#partial switch p in data(ctx, pattern) {
	case tree.Poly_Type:
		if t.kind == .Invalid || t.kind == .Void || is_untyped(t) { return false }
		if old, ok := env[p.name]; ok { return old == t }
		env[p.name] = t
		append(order, p.name)
		return p.specialization == 0 || infer(ctx, env, order, p.specialization, t, true)
	case tree.Array_Type:
		if p.len == 0 { return t.kind == .Slice && infer(ctx, env, order, p.elem, t.elem, exact) }
		if t.kind != .Array || !infer(ctx, env, order, p.elem, t.elem, exact) { return false }
		if !exact { return true }
		n := check_expr(ctx, p.len, t_int)
		return n.kind == .Const_Int && n.int_val == i128(t.count)
	case tree.Map_Type: return t.kind == .Map && infer(ctx, env, order, p.key, t.key, exact) && infer(ctx, env, order, p.value, t.elem, exact)
	case tree.Dynamic_Array_Type: return t.kind == .Dynamic && !t.text && infer(ctx, env, order, p.elem, t.elem, exact)
	case tree.Pointer_Type:       return t.kind == .Pointer && infer(ctx, env, order, p.elem, t.elem, exact)
	case tree.Multi_Pointer_Type: return t.kind == .Multi_Pointer && infer(ctx, env, order, p.elem, t.elem, exact)
	case tree.Call_Expr:
		e := entity_of(ctx, p.expr, true)
		if e == nil || t.kind != .Struct || t.entity == nil || origin(t.entity) != origin(e) || len(t.args) != int(p.args.count) { return false }
		for a, i in nodes(ctx, p.args) { if !infer(ctx, env, order, a, t.args[i], exact) { return false } }
	case tree.Proc_Type:
		slots := slots_of(ctx, p)
		if t.kind != .Proc || len(slots) != len(t.params) { return false }
		for s, i in slots { if s.type != 0 && !infer(ctx, env, order, s.type, t.params[i].type, exact) { return false } }
		if p.results.count == 1 { return infer(ctx, env, order, data(ctx, nodes(ctx, p.results)[0]).(tree.Field).type, t.result, exact) }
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
instantiate_struct :: proc(ctx: ^Ctx, n: Node_Id, given: []Node_Id, alias: ^Entity) -> ^Type {
	e := origin(alias)
	x := data(e.ctx, e.expr).(tree.Struct_Type)
	names: [dynamic]string
	for id in nodes(e.ctx, x.poly_params) {
		f := data(e.ctx, id).(tree.Field)
		for name in nodes(e.ctx, f.names) {
			p, ok := data(e.ctx, name).(tree.Poly_Type)
			_, is_typeid := data(e.ctx, f.type).(tree.Typeid_Type)
			if !ok || !is_typeid { unsupported(ctx, n, "struct parameters other than `$T: typeid`"); return t_invalid }
			append(&names, p.name)
		}
	}
	if len(names) != len(given) {
		label(err(ctx, n, "E0107", fmt.aprintf("`%s` takes %d type arguments, but %d were given", e.name, len(names), len(given)), ""), ctx.c.sink, e.span, "declared here")
		return t_invalid
	}
	env: map[string]^Type
	args := make([]^Type, len(names))
	shown := make([]string, len(names))
	for a, i in given {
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
		label(err(ctx, n, "E0275", fmt.aprintf("more than %d instantiations of parametric types lead to one another", MAX_GENERIC), "each needs yet another one"), ctx.c.sink, e.span, fmt.aprintf("while instantiating `%s`", e.name))
		return t_invalid
	}
	ctx.c.structs += 1
	defer ctx.c.structs -= 1
	resolve_named_type(sctx, holder, e.expr, fmt.aprintf("%s(%s)", e.name, strings.join(shown, ", ")), cname, args)
	return holder.type
}

// Builtins.

@(private)
check_builtin :: proc(ctx: ^Ctx, n: Node_Id, given: []Node_Id, e: ^Entity, hint: ^Type) -> ^Expr {
	span := span_of(ctx, n)
	b := e.builtin
	count :: proc(ctx: ^Ctx, n: Node_Id, given: []Node_Id, name: string, lo, hi: int) -> bool {
		if len(given) >= lo && len(given) <= hi { return true }
		err(ctx, n, "E0061", fmt.aprintf("wrong number of arguments to `%s`", name), fmt.aprintf("takes %d", lo) if lo == hi else fmt.aprintf("takes %d to %d", lo, hi))
		return false
	}
	for a in given { if _, named := data(ctx, a).(tree.Field_Value); named { unsupported(ctx, a, "named arguments to built-in procedures"); return bad(ctx, n) } }
	make_expr :: proc(b: Builtin, t: ^Type, span: Span, args: ..Arg) -> ^Expr {
		list := make([]Arg, len(args))
		copy(list, args)
		return new_clone(Expr{kind = .Builtin, builtin = b, type = t, span = span, args = list})
	}
	borrow :: proc(ctx: ^Ctx, n: Node_Id, want: ^Type = nil) -> Arg {
		a := call_arg(ctx, n)
		x := check_operand(ctx, a.node, want)
		if x.kind != .Invalid && a.mode != .None && a.mode != .In {
			error(ctx.c.sink, "E0308", a.span, fmt.aprintf("argument is passed as `%s`, but it is only read here", mode_name(a.mode)), "expected `in`")
			x = bad(ctx, n)
		}
		if want != nil { x = convert(ctx, x, want) }
		return {expr = x, mode = a.mode, span = a.span}
	}
	// The receiver of append, pop and clear.
	receiver :: proc(ctx: ^Ctx, n: Node_Id, name: string, arrays, maps: bool) -> Arg {
		a := call_arg(ctx, n)
		if a.is_ref { a.mode, a.node = .Inout, data(ctx, a.node).(tree.Unary_Expr).expr }
		x := check_operand(ctx, a.node, nil)
		if x.kind == .Invalid { return {expr = x} }
		if a.mode != .Inout {
			help(error(ctx.c.sink, "E0308", a.span, fmt.aprintf("`%s` modifies its first argument", name), "parameter is `inout`"), ctx.c.sink, fmt.aprintf("write `inout %s`", describe(x)))
			return {expr = bad(ctx, n)}
		}
		if !(arrays && x.type.kind == .Dynamic) && !(maps && x.type.kind == .Map) {
			what := "a `[dynamic]` array or a `map`" if arrays && maps else "a `map`" if maps else "a `[dynamic]` array"
			error(ctx.c.sink, "E0308", x.span, fmt.aprintf("`%s` needs %s, found `%s`", name, what, x.type.name), "not a map" if maps && !arrays else "not a dynamic array")
			return {expr = bad(ctx, n)}
		}
		if !require_mutable(ctx, a.node, x, "E0596", "borrow as `inout`") { return {expr = bad(ctx, n)} }
		return {expr = x, mode = .Inout, span = a.span}
	}

	#partial switch b {
	case .Len, .Cap:
		if !count(ctx, n, given, e.name, 1, 1) { return bad(ctx, n) }
		a := borrow(ctx, given[0])
		if a.expr.kind == .Invalid { return a.expr }
		if a.expr.type.kind == .Array { return new_clone(Expr{kind = .Const_Int, type = t_int, span = span, int_val = i128(a.expr.type.count)}) }
		if a.expr.kind == .Const_String && b == .Len { return new_clone(Expr{kind = .Const_Int, type = t_int, span = span, int_val = i128(len(a.expr.str_val))}) }
		#partial switch a.expr.type.kind {
		case .Dynamic, .Map: return make_expr(b, t_int, span, a) // of a map, the entries it has room for
		case .Slice, .String: if b == .Len { return make_expr(b, t_int, span, a) }
		}
		err(ctx, n, "E0308", fmt.aprintf("`%s` does not apply to `%s`", e.name, a.expr.type.name), "")
	case .Append:
		if !count(ctx, n, given, e.name, 2, 1<<20) { return bad(ctx, n) }
		args := make([]Arg, len(given))
		args[0] = receiver(ctx, given[0], e.name, true, false)
		if args[0].expr.kind == .Invalid { return args[0].expr }
		for i in 1..<len(given) {
			if args[0].expr.type.text && is_wide_rune(ctx, given[i]) {
				help(err(ctx, given[i], "E0308", "this character takes more than one byte", "`append` adds one byte"), ctx.c.sink, "use `strings.write_rune` of `std:strings`")
				return bad(ctx, n)
			}
			args[i] = check_argument(ctx, Param{type = args[0].expr.type.elem, mode = .Sink}, call_arg(ctx, given[i]), nil)
			if args[i].expr.kind == .Invalid { return args[i].expr }
		}
		return make_expr(b, t_void, span, ..args)
	case .Pop, .Clear:
		if !count(ctx, n, given, e.name, 1, 1) { return bad(ctx, n) }
		a := receiver(ctx, given[0], e.name, true, b == .Clear)
		if a.expr.kind == .Invalid { return a.expr }
		return make_expr(b, a.expr.type.elem if b == .Pop else t_void, span, a)
	case .Delete_Key:
		if !count(ctx, n, given, e.name, 2, 2) { return bad(ctx, n) }
		a := receiver(ctx, given[0], e.name, false, true)
		if a.expr.kind == .Invalid { return a.expr }
		k := borrow(ctx, given[1], t_string if a.expr.type.key == t_owned else a.expr.type.key)
		if k.expr.kind == .Invalid { return k.expr }
		return make_expr(b, tuple_of({a.expr.type.key, a.expr.type.elem}), span, a, k)
	case .Clone:
		if !count(ctx, n, given, e.name, 1, 1) { return bad(ctx, n) }
		a := borrow(ctx, given[0])
		if a.expr.kind == .Invalid { return a.expr }
		t := a.expr.type
		visited: [dynamic]^Type
		if t.kind == .Slice { t = dynamic_of(t.elem) } else if t.kind == .String { t = t_owned }
		if !needs_drop(t) || any_component(t, proc(t: ^Type) -> bool { return t.kind == .Thread }, &visited) {
			err(ctx, n, "E0308", fmt.aprintf("`clone` does not apply to `%s`", t.name), "a thread has one owner" if needs_drop(t) else "a plain value is copied by assigning it")
			return bad(ctx, n)
		}
		return make_expr(b, t, span, a)
	case .Make:
		if !count(ctx, n, given, e.name, 1, 3) { return bad(ctx, n) }
		t := resolve_type(ctx, given[0])
		if t.kind == .Invalid { return bad(ctx, n) }
		if t.kind == .Map && !count(ctx, n, given, e.name, 1, 2) { return bad(ctx, n) }
		if t.kind != .Dynamic && t.kind != .Map || t.text {
			help(err(ctx, n, "E0308", fmt.aprintf("`make` cannot create `%s`", t.name), "slices borrow; they never own memory" if t.kind == .Slice else ""), ctx.c.sink, "use `make([dynamic]T, len)`, which owns its elements")
			return bad(ctx, n)
		}
		args: [dynamic]Arg
		for a in given[1:] {
			v := check_index_value(ctx, a)
			if v.kind == .Invalid { return v }
			append(&args, Arg{expr = v, span = v.span})
		}
		return make_expr(b, t, span, ..args[:])
	case .New:
		if !need_unsafe(ctx, n, fmt.aprintf("`%s`", e.name), "returns an owning raw pointer that nothing will free") || !count(ctx, n, given, e.name, 1, 1) { return bad(ctx, n) }
		if (e.real if e.real != "" else e.name) == "new_clone" {
			x := check_expr(ctx, given[0])
			if x.kind == .Invalid { return x }
			x = convert(ctx, x, default_type(x.type))
			if x.kind == .Invalid { return x }
			if has_borrow(x.type) || x.type.kind == .Void || is_untyped(x.type) {
				err(ctx, given[0], "E0308", fmt.aprintf("`new_clone` does not apply to `%s`", x.type.name), "a borrow cannot be followed through a raw pointer" if has_borrow(x.type) else "")
				return bad(ctx, n)
			}
			return make_expr(b, pointer_to(x.type), span, Arg{expr = x, mode = .Sink, span = x.span})
		}
		t := resolve_type(ctx, given[0])
		return make_expr(b, pointer_to(t), span) if t.kind != .Invalid else bad(ctx, n)
	case .Delete, .Free:
		if !count(ctx, n, given, e.name, 1, 1) { return bad(ctx, n) }
		a := call_arg(ctx, given[0])
		x := check_operand(ctx, a.node, nil)
		if ctx.unsafe == 0 {
			d := err(ctx, n, "E0133", "manual deallocation is forbidden in safe code", fmt.aprintf("`%s` requires an `unsafe` block", e.name))
			help(d, ctx.c.sink, "remove this call: owned values are freed automatically when their scope ends")
			return bad(ctx, n)
		}
		if x.kind == .Invalid { return x }
		if b == .Delete && x.type.kind != .Dynamic && x.type.kind != .Map || b == .Free && x.type.kind != .Pointer && x.type.kind != .Rawptr {
			err(ctx, n, "E0308", fmt.aprintf("`%s` does not apply to `%s`", e.name, x.type.name), "")
			return bad(ctx, n)
		}
		return make_expr(b, t_void, span, Arg{expr = x, mode = .Sink, span = a.span})
	case .Raw_Data:
		if !need_unsafe(ctx, n, "`raw_data`", "returns an untracked pointer") || !count(ctx, n, given, e.name, 1, 1) { return bad(ctx, n) }
		a := borrow(ctx, given[0])
		if a.expr.kind == .Invalid { return a.expr }
		#partial switch a.expr.type.kind {
		case .Slice, .Dynamic: return make_expr(b, multi_pointer_to(a.expr.type.elem), span, a)
		case .String: return make_expr(b, multi_pointer_to(t_u8), span, a)
		}
		err(ctx, n, "E0308", fmt.aprintf("`raw_data` does not apply to `%s`", a.expr.type.name), "")
	case .Assert:
		if !count(ctx, n, given, e.name, 1, 2) { return bad(ctx, n) }
		cond := check_condition(ctx, given[0])
		msg := convert(ctx, check_expr(ctx, given[1], t_string), t_string) if len(given) > 1 else new_clone(Expr{kind = .Const_String, type = t_string, span = span})
		if cond.kind == .Invalid || msg.kind == .Invalid { return bad(ctx, n) }
		return make_expr(b, t_void, span, Arg{expr = cond}, Arg{expr = msg})
	case .Panic:
		if !count(ctx, n, given, e.name, 1, 1) { return bad(ctx, n) }
		msg := convert(ctx, check_expr(ctx, given[0], t_string), t_string)
		return make_expr(b, t_void, span, Arg{expr = msg}) if msg.kind != .Invalid else msg
	case .Exit:
		if !count(ctx, n, given, e.name, 1, 1) { return bad(ctx, n) }
		code := convert(ctx, check_expr(ctx, given[0], t_int), t_int)
		return make_expr(b, t_void, span, Arg{expr = code}) if code.kind != .Invalid else code
	case .Min, .Max, .Abs:
		if b != .Abs && len(given) == 1 && is_type(ctx, given[0]) {
			t := resolve_type(ctx, given[0])
			if t.kind == .Int {
				lo, hi := int_range(t)
				return new_clone(Expr{kind = .Const_Int, type = t, span = span, int_val = lo if b == .Min else hi})
			}
			if t.kind != .Invalid { err(ctx, n, "E0308", fmt.aprintf("`%s` of type `%s`", e.name, t.name), "expected an integer type") }
			return bad(ctx, n)
		}
		if !count(ctx, n, given, e.name, 1 if b == .Abs else 2, 1 if b == .Abs else 2) { return bad(ctx, n) }
		x := check_expr(ctx, given[0], hint)
		y := check_expr(ctx, given[1], hint) if b != .Abs else x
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
	case .Clamp:
		if !count(ctx, n, given, e.name, 3, 3) { return bad(ctx, n) }
		x, lo, hi := check_expr(ctx, given[0], hint), check_expr(ctx, given[1], hint), check_expr(ctx, given[2], hint)
		t := unify_operands(ctx, n, &x, &lo)
		if t.kind != .Invalid { t = unify_operands(ctx, n, &x, &hi) }
		if t.kind != .Invalid { t = unify_operands(ctx, n, &lo, &hi) }
		if t.kind == .Invalid { return bad(ctx, n) }
		if x.kind == lo.kind && lo.kind == hi.kind && (x.kind == .Const_Int || x.kind == .Const_Float) {
			out := new_clone(x^)
			out.type, out.span = t, span
			out.int_val, out.flt_val = min(max(x.int_val, lo.int_val), hi.int_val), min(max(x.flt_val, lo.flt_val), hi.flt_val)
			return out
		}
		t = default_type(t)
		x, lo, hi = convert(ctx, x, t), convert(ctx, lo, t), convert(ctx, hi, t)
		if x.kind == .Invalid || lo.kind == .Invalid || hi.kind == .Invalid { return bad(ctx, n) }
		if !is_numeric(t) {
			err(ctx, n, "E0308", fmt.aprintf("`clamp` does not apply to `%s`", t.name), "expected numbers")
			return bad(ctx, n)
		}
		return make_expr(b, t, span, Arg{expr = x}, Arg{expr = lo}, Arg{expr = hi})
	case .Print, .Text: return check_print(ctx, n, given, e.real if e.real != "" else e.name, b)
	case .Print_To:
		if !count(ctx, n, given, e.name, 1, 1<<20) { return bad(ctx, n) }
		return check_print(ctx, n, given, e.real if e.real != "" else e.name, b)
	case .Spawn: return check_spawn(ctx, n, given)
	case .Join:
		if !count(ctx, n, given, e.name, 1, 1) { return bad(ctx, n) }
		a := check_argument(ctx, Param{type = t_thread, mode = .Sink}, call_arg(ctx, given[0]), nil)
		return make_expr(b, t_void, span, a) if a.expr.kind != .Invalid else a.expr
	}
	return bad(ctx, n)
}

// Whether `n` is a character constant outside of ASCII.
@(private)
is_wide_rune :: proc(ctx: ^Ctx, n: Node_Id) -> bool {
	#partial switch x in data(ctx, n) {
	case tree.Paren_Expr: return is_wide_rune(ctx, x.expr)
	case tree.Basic_Lit, tree.Ident, tree.Selector_Expr:
		e := check_expr(ctx, n)
		return e.kind == .Const_Int && e.type.kind == .Untyped_Rune && e.int_val >= 0x80
	}
	return false
}

// What the runtime's buffers have room for.
@(private) MAX_WIDTH :: 1024
@(private) MAX_PRECISION :: 100

// Where `sbprint` writes: a `[dynamic]u8`, or a builder, which is a struct with nothing but `buf: [dynamic]u8`.
@(private)
text_buffer :: proc(ctx: ^Ctx, n: Node_Id, name: string) -> Arg {
	a := call_arg(ctx, n)
	if a.is_ref { a.mode, a.node = .Inout, data(ctx, a.node).(tree.Unary_Expr).expr }
	x := check_operand(ctx, a.node, nil)
	if x.kind == .Invalid { return {expr = x} }
	if a.mode != .Inout {
		help(error(ctx.c.sink, "E0308", a.span, fmt.aprintf("`%s` modifies its first argument", name), "parameter is `inout`"), ctx.c.sink, fmt.aprintf("write `inout %s`", describe(x)))
		return {expr = bad(ctx, n)}
	}
	if !require_mutable(ctx, a.node, x, "E0596", "borrow as `inout`") { return {expr = bad(ctx, n)} }
	if t := x.type; t.kind == .Struct && len(t.fields) == 1 && t.fields[0].name == "buf" {
		x = new_clone(Expr{kind = .Field, type = t.fields[0].type, span = x.span, a = x})
	}
	if x.type != dynamic_of(t_u8) {
		error(ctx.c.sink, "E0308", x.span, fmt.aprintf("`%s` writes to a `[dynamic]u8` or a `strings.Builder`, found `%s`", name, x.type.name), "not a text buffer")
		return {expr = bad(ctx, n)}
	}
	return {expr = x, mode = .Inout, span = a.span}
}

@(private)
check_print :: proc(ctx: ^Ctx, n: Node_Id, given: []Node_Id, name: string, b: Builtin) -> ^Expr {
	args: [dynamic]Arg
	given := given
	if b == .Print_To {
		to := text_buffer(ctx, given[0], name)
		if to.expr.kind == .Invalid { return to.expr }
		append(&args, to)
		given = given[1:]
	}
	piece :: proc(ctx: ^Ctx, args: ^[dynamic]Arg, text: string, span: Span) {
		if text != "" { append(args, Arg{expr = new_clone(Expr{kind = .Const_String, type = t_string, span = span, str_val = text})}) }
	}
	value :: proc(ctx: ^Ctx, args: ^[dynamic]Arg, n: Node_Id, verb: u8 = 'v', format := Format{precision = -1}) -> bool {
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
		case 'x', 'X', 'o': ok = t == .Int || t == .Rune
		case 'c': ok = t == .Int || t == .Rune
		case 's': ok = t == .String || t == .Cstring || x.type == t_owned
		case 'f': ok = t == .Float
		case 't': ok = t == .Bool
		}
		if !ok {
			help(err(ctx, n, "E0658", fmt.aprintf("printing `%s` with `%%%c`: not supported by Safe Odin yet", x.type.name, rune(verb)), "unsupported"), ctx.c.sink, "use `%v`")
			return false
		}
		if format.zero && !is_numeric(x.type) || format.precision >= 0 && t != .Float {
			err(ctx, n, "E0658", fmt.aprintf("this format does not apply to `%s`: not supported by Safe Odin yet", x.type.name), "neither padded with zeros nor rounded" if t != .Float else "")
			return false
		}
		append(args, Arg{expr = x, mode = a.mode, span = a.span, verb = verb, format = format})
		return true
	}
	span := span_of(ctx, n)
	formatted := strings.contains(name, "printf")
	if formatted {
		format := check_expr(ctx, given[0], t_string) if len(given) > 0 else bad(ctx, n)
		if format.kind != .Const_String {
			if format.kind != .Invalid || len(given) == 0 { err(ctx, n, "E0308", "the format must be a constant string", "needed to check the arguments") }
			return bad(ctx, n)
		}
		next, start := 1, 0
		s := format.str_val
		for i := 0; i < len(s); i += 1 {
			if s[i] == '{' || s[i] == '}' {
				// A brace is written twice; one alone starts another kind of verb.
				if i+1 == len(s) || s[i+1] != s[i] { unsupported(ctx, given[0], "a single brace in a format (`{{` and `}}` print one)"); return bad(ctx, n) }
				piece(ctx, &args, s[start:i+1], format.span)
				i += 1
				start = i+1
				continue
			}
			if s[i] != '%' { continue }
			piece(ctx, &args, s[start:i], format.span)
			i += 1
			f := Format{precision = -1}
			for ; i < len(s) && (s[i] == '-' || s[i] == '0'); i += 1 { if s[i] == '-' { f.left = true } else { f.zero = true } }
			number :: proc(s: string, i: ^int) -> (n: int) {
				for ; i^ < len(s) && s[i^] >= '0' && s[i^] <= '9'; i^ += 1 { n = min(n*10 + int(s[i^]-'0'), 1<<20) }
				return
			}
			f.width = number(s, &i)
			if i < len(s) && s[i] == '.' { i += 1; f.precision = number(s, &i) }
			if f.left { f.zero = false }
			start = i+1
			verb := s[i] if i < len(s) else 0
			if f.width > MAX_WIDTH || f.precision > MAX_PRECISION {
				err(ctx, given[0], "E0308", fmt.aprintf("a width is at most %d and a precision at most %d", MAX_WIDTH, MAX_PRECISION), "")
				return bad(ctx, n)
			}
			switch verb {
			case '%': piece(ctx, &args, "%", format.span)
			case 'v', 'd', 's', 'f', 't', 'c', 'x', 'X', 'o':
				if next >= len(given) {
					err(ctx, n, "E0061", "the format names more values than were given", "missing argument")
					return bad(ctx, n)
				}
				if !value(ctx, &args, given[next], verb, f) { return bad(ctx, n) }
				next += 1
			case:
				unsupported(ctx, given[0], "this format verb")
				return bad(ctx, n)
			}
		}
		if start <= len(s) { piece(ctx, &args, s[start:], format.span) }
		if next < len(given) {
			err(ctx, given[next], "E0061", "argument is not used by the format", "extra argument")
			return bad(ctx, n)
		}
	} else {
		for a in given { if !value(ctx, &args, a) { return bad(ctx, n) } }
	}
	line := strings.has_suffix(name, "ln")
	return new_clone(Expr{kind = .Builtin, builtin = b, type = t_owned if b == .Text else t_void, span = span, args = args[:], flag = name[0] == 'e', spaced = !formatted, index = 1 if line else 0})
}

// `thread.spawn(entry, args...)`: everything handed over must be owned by, or copied into, the new thread.
@(private)
check_spawn :: proc(ctx: ^Ctx, n: Node_Id, given: []Node_Id) -> ^Expr {
	if len(given) == 0 {
		err(ctx, n, "E0061", "`spawn` needs a procedure to run", "")
		return bad(ctx, n)
	}
	entry := check_expr(ctx, given[0])
	if entry.kind == .Invalid { return entry }
	if entry.type.kind != .Proc || entry.type.result.kind != .Void {
		err(ctx, given[0], "E0308", fmt.aprintf("a thread runs a procedure without results, found `%s`", entry.type.name), "")
		return bad(ctx, n)
	}
	if len(entry.type.params) != len(given)-1 {
		err(ctx, n, "E0061", fmt.aprintf("the thread's procedure takes %d arguments, but %d were given", len(entry.type.params), len(given)-1), "")
		return bad(ctx, n)
	}
	args := make([]Arg, len(given))
	args[0] = {expr = entry, span = entry.span}
	reject :: proc(ctx: ^Ctx, p: Param, a: Call_Arg, message, why: string) -> ^Expr {
		d := error(ctx.c.sink, "E0277", a.span, message, why)
		label(d, ctx.c.sink, p.span, "handed to the new thread here")
		help(d, ctx.c.sink, "move an owned value with `sink`, or pass a copy; share results by joining the thread")
		return new_clone(Expr{kind = .Invalid, type = t_invalid, span = a.span})
	}
	for p, i in entry.type.params {
		a := call_arg(ctx, given[i+1])
		if a.mode == .Inout || a.is_ref || p.mode == .Inout {
			return reject(ctx, p, a, "unsynchronized cross-thread access: `inout` state cannot be shared with a thread", "the spawning thread could access it at the same time")
		}
		// A constant's text outlives every thread.
		constant := p.type.kind == .String && a.mode == .None && check_operand(ctx, a.node, p.type).kind == .Const_String
		if !is_send(p.type) && !constant {
			return reject(ctx, p, a, fmt.aprintf("`%s` cannot be sent to another thread", p.type.name), "borrows and raw pointers are not `Send`" if p.type.kind != .String else "a `string` is a borrow of someone's text; hand over a `String`")
		}
		if a.mode == .In || p.mode != .Sink && !is_scalar(p.type) {
			return reject(ctx, p, a, "unsynchronized cross-thread access: a borrow cannot be shared with a thread", "the borrow could outlive its owner")
		}
		args[i+1] = check_argument(ctx, p, a, nil)
		args[i+1].mode = .Sink
		if args[i+1].expr.kind == .Invalid { return args[i+1].expr }
	}
	return new_clone(Expr{kind = .Builtin, builtin = .Spawn, type = t_thread, span = span_of(ctx, n), args = args})
}
