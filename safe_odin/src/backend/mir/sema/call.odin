package sema

import "std:fmt"
import "std:math"
import "std:strings"
import "tree"

// One argument slot of a declared procedure, `$T: typeid` parameters included.
@(private)
Slot :: struct {
	node:    Node_Id, // the name
	name:    string,
	binds:   string,  // the `$T` this slot binds, or ""
	type:    Node_Id, // its mode aside
	default: Node_Id,
}

@(private)
Call_Arg :: struct {
	node:   Node_Id, // without the mode
	mode:   Mode,
	span:   Span,
	is_ref: bool, // spelled `&x`
}

// An argument's mode belongs to the whole argument, whose leftmost part shares its offset; noting
// the offset keeps that part from being mistaken for a stray annotation.

@(private)
call_arg :: proc(inout c: Checker, n: Node_Id) -> Call_Arg {
	a := Call_Arg{node = n, span = span_of(c, n)}
	if m, ok := mode_at(c, n); ok {
		a.mode = m.mode
		c.tree.files[c.ctx.file].annotations.arguments[a.span.start] = true
		a.span.start = m.span.start
	} else if u, is_unary := data(c, n).(tree.Unary_Expr); is_unary && u.op == .And {
		a.is_ref = true
	}
	return a
}

// What `&x` refers to.
@(private="file")
referred :: proc(c: Checker, n: Node_Id) -> Node_Id {
	u, _ := data(c, n).(tree.Unary_Expr)
	return u.expr
}

// Lists of parameters and results consist of nothing but fields.
@(private="file")
field_at :: proc(c: Checker, l: List, i: int) -> tree.Field {
	f, _ := data(c, node(c, l, i)).(tree.Field)
	return f
}

@(private="file")
invalid :: proc(span: Span) -> Expr { return Expr{kind = .Invalid, type = T_INVALID, span = span} }

// An argument that was wrong.
@(private="file")
bad_arg :: proc(inout c: Checker, x: Expr) -> Arg { return Arg{expr = keep(inout c, x)} }

@(private="file")
is_bad :: proc(c: Checker, a: Arg) -> bool { return c.exprs[a.expr].kind == .Invalid }

@(private)
check_call :: proc(inout c: Checker, n: Node_Id, call: tree.Call_Expr, hint: Type_Id) -> Expr {
	given := call.args
	if call.spread { unsupported(inout c, n, "spreading a slice into arguments"); return bad(c, n) }
	if is_type(inout c, call.expr) {
		t := resolve_type(inout c, call.expr)
		if given.count != 1 {
			if kind_of(c, t) != .Invalid {
				text := fmt.aprintf("conversion to `%s` takes one value", type_name(c, t))
				err(inout c, n, "E0061", sink text)
			}
			return bad(c, n)
		}
		a := call_arg(inout c, node(c, given, 0))
		x := check_operand(inout c, a.node, t)
		if x.kind == .Invalid { return x }
		// Between `String` and `[dynamic]u8` the memory changes hands; every other conversion only reads.
		moves := needs_drop(c, x.type) && needs_drop(c, t)
		if a.mode == .Inout || a.mode != .None && moves != (a.mode == .Sink) {
			error(inout c.sink, "E0308", a.span, fmt.aprintf("argument is passed as `%s`, but this conversion %s", mode_name(a.mode), "takes it over" if moves else "only reads it"), "wrong mode")
			return bad(c, n)
		}
		if moves && a.mode == .None && is_place(c, x) && x.type != t {
			name := describe(c, x)
			help(error(inout c.sink, "E0308", a.span, fmt.aprintf("moving `%s` into this conversion must be explicit", name), "gives its memory away"), inout c.sink, fmt.aprintf("write `sink %s`; it cannot be used afterwards", name))
			return bad(c, n)
		}
		return check_cast(inout c, n, x, t)
	}
	e := entity_of(inout c, call.expr)
	if e != 0 && c.entities[e].kind == .Builtin { return check_builtin(inout c, n, given, e, hint) }
	if e != 0 && c.entities[e].kind == .Proc {
		slots := declared_slots(inout c, e)
		filled, matched := bind_arguments(inout c, n, given, e, slots[:])
		if !matched { return bad(c, n) }
		inst: Inst_Id
		known := make([dynamic]Expr, len(slots))
		if c.entities[e].generic {
			inst = instantiate_proc(inout c, n, e, slots[:], filled[:], inout known)
			if inst == 0 { return bad(c, n) }
		} else {
			resolve(inout c, e)
			inst = c.entities[e].inst
			if inst == 0 { return bad(c, n) } // its signature depends on this very call
		}
		if c.insts[inst].is_foreign {
			what := fmt.aprintf("call to foreign procedure `%s`", c.entities[e].name)
			if !need_unsafe(inout c, n, sink what, "C code is outside the compiler's guarantees") { return bad(c, n) }
		}
		type, env := c.insts[inst].type, c.insts[inst].env
		callee := Expr{kind = .Proc, type = type, span = span_of(c, call.expr), inst = inst}
		values: [dynamic]Node_Id
		// Procedures with equal signatures share one type, so names and defaults come from the declaration.
		params: [dynamic]Param
		file := c.entities[e].ctx.file
		checked: [dynamic]Expr
		for s, i in slots {
			if s.binds != "" { continue }
			append(inout checked, known[i])
			p := param_of(c.types, type, len(params))
			p.default = s.default
			if s.node != 0 { p.span = tree.node_span(c.tree.files[file], s.node) }
			append(inout params, p)
			append(inout values, filled[i])
		}
		return finish_call(inout c, n, callee, params[:], values[:], checked[:], e, env)
	}
	callee := check_expr(inout c, call.expr)
	if callee.kind == .Invalid { return callee }
	if kind_of(c, callee.type) != .Proc {
		text := fmt.aprintf("`%s` is not callable", type_name(c, callee.type))
		err(inout c, call.expr, "E0618", sink text, "not a procedure")
		return bad(c, n)
	}
	want := int(c.types.all[callee.type].params.count)
	if int(given.count) != want {
		err(inout c, n, "E0061", fmt.aprintf("this procedure takes %d arguments, but %d were given", want, int(given.count)))
		return bad(c, n)
	}
	params: [dynamic]Param
	values: [dynamic]Node_Id
	for i in 0..<want {
		append(inout params, param_of(c.types, callee.type, i))
		append(inout values, node(c, given, i))
	}
	return finish_call(inout c, n, callee, params[:], values[:], nil, 0, List{})
}

@(private="file")
finish_call :: proc(inout c: Checker, n: Node_Id, callee: Expr, params: []Param, values: []Node_Id, checked: []Expr, e: Entity_Id, env: List) -> Expr {
	args: [dynamic]Arg
	ok := true
	for p, i in params {
		if values[i] == 0 {
			if !c.entities[e].generic {
				check_defaults(inout c, e)
				if c.insts[callee.inst].defaults == .Bad { return bad(c, n) }
			}
			outer, user, home := c.ctx.defaulting, c.ctx.inst, c.entities[e].ctx
			v := default_value(inout c, outer, user, callee.inst, home, env, p, i)
			append(inout args, Arg{expr = keep(inout c, v), mode = p.mode, span = v.span})
		} else {
			a := call_arg(inout c, values[i])
			append(inout args, check_argument(inout c, p, a, e, checked[i] if i < len(checked) else Expr{}))
		}
		ok &&= !is_bad(c, args[i])
	}
	if !ok { return bad(c, n) }
	order := written_order(c, values)
	return Expr{kind = .Call, type = c.types.all[callee.type].result, span = span_of(c, n), a = keep(inout c, callee), args = keep_args(inout c, args[:]), order = keep_order(inout c, order[:])}
}

// Named arguments may come in any order, and are evaluated in the one they are written in. Default values follow.
@(private="file")
written_order :: proc(c: Checker, values: []Node_Id) -> [dynamic]int {
	order: [dynamic]int
	for v, i in values {
		if v == 0 { continue }
		append(inout order, i)
		start := span_of(c, v).start
		for j := len(order) - 1; j > 0 && span_of(c, values[order[j-1]]).start > start; j -= 1 {
			order[j] = order[j-1]
			order[j-1] = i
		}
	}
	for v, i in values { if v == 0 { append(inout order, i) } }
	return order
}

// A default value belongs to the scope of the procedure `of` that declares it, and is computed in `user`.
@(private="file")
default_value :: proc(inout c: Checker, outer: int, user, of: Inst_Id, home: Ctx, env: List, p: Param, index: int) -> Expr {
	saved, count := c.ctx, c.defaults
	if outer == 0 { c.defaults = 0 }
	c.ctx = home
	c.ctx.env, c.ctx.inst, c.ctx.owner = env, user, c.insts[of].cname
	c.ctx.scope = add_scope(inout c, Scope{parent = home.scope, boundary = true})
	c.ctx.unsafe, c.ctx.loops = 0, len(c.loops)
	x := fill_in(inout c, outer, of, p, index)
	c.ctx = saved
	if outer == 0 { c.defaults = count }
	return x
}

@(private="file")
fill_in :: proc(inout c: Checker, outer: int, of: Inst_Id, p: Param, index: int) -> Expr {
	for d := outer; d != 0; d = c.defaulting[d-1].outer {
		if c.defaulting[d-1].inst != of || c.defaulting[d-1].index != index { continue }
		err(inout c, p.default, "E0391", fmt.aprintf("the default value of `%s` is defined in terms of itself", p.name), "cycle")
		return bad(c, p.default)
	}
	c.defaults += 1
	if c.defaults > MAX_DEFAULTS {
		if c.defaults == MAX_DEFAULTS+1 { err(inout c, p.default, "E0275", fmt.aprintf("one call leads to more than %d default values", MAX_DEFAULTS), "needs yet another one") }
		return bad(c, p.default)
	}
	append(inout c.defaulting, Defaulting{inst = of, index = index, outer = outer})
	c.ctx.defaulting = len(c.defaulting)
	v := check_expr(inout c, p.default, p.type)
	x := convert(inout c, v, p.type)
	lent := p.mode != .Inout || can_lend(inout c, p.default, inout x)
	pop(inout c.defaulting)
	return x if lent else bad(c, p.default)
}

// Whether a default value may be written to: a value made for the call may, others as if they were passed.
@(private="file")
can_lend :: proc(inout c: Checker, n: Node_Id, inout x: Expr) -> bool {
	if x.kind == .Invalid || x.kind == .Zero { return true }
	if kind_of(c, x.type) != .Slice { return !is_place(c, x) || require_mutable(inout c, n, x, "E0596", "borrow as `inout`") }
	if x.kind == .Slice {
		base := c.exprs[x.a]
		if kind_of(c, base.type) != .Slice {
			if !require_mutable(inout c, n, base, "E0596", "borrow as `inout`") { return false }
			x.flag = true
			return true
		}
	}
	err(inout c, n, "E0596", "cannot lend a shared slice as `inout`", "a slice is a shared borrow of its elements")
	return false
}

// Checks the default values of a procedure that is not generic, whether or not a call uses them.
@(private)
check_defaults :: proc(inout c: Checker, e: Entity_Id) {
	inst, home := c.entities[e].inst, c.entities[e].ctx
	if c.insts[inst].defaults != .Unchecked { return }
	c.insts[inst].defaults = .Checked
	type := c.insts[inst].type
	for s, i in declared_slots(inout c, e) {
		if s.default == 0 || i >= int(c.types.all[type].params.count) { continue }
		p := param_of(c.types, type, i)
		p.name, p.default = s.name, s.default
		if kind_of(c, p.type) == .Invalid || default_value(inout c, 0, inst, inst, home, List{}, p, i).kind == .Invalid { c.insts[inst].defaults = .Bad }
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
@(private="file")
check_argument :: proc(inout c: Checker, p: Param, given: Call_Arg, e: Entity_Id, checked := Expr{}) -> Arg {
	wrong :: proc(inout c: Checker, p: Param, a: Call_Arg, e: Entity_Id, sink text: String, sink hint: String) -> Arg {
		d := error(inout c.sink, "E0308", a.span, sink text, fmt.aprintf("parameter is `%s`", mode_name(p.mode)))
		if e != 0 { label(d, inout c.sink, p.span, "parameter declared here") }
		help(d, inout c.sink, sink hint)
		return bad_arg(inout c, invalid(a.span))
	}
	a := given
	// `&x` is accepted as another spelling of `inout x`.
	if a.is_ref && p.mode == .Inout {
		a.mode = .Inout
		a.node = referred(c, a.node)
	}
	// What the type of a parameter was inferred from is not checked again, or every call around it would do so twice.
	x := checked
	if x.kind == .Invalid || x.type != p.type || is_untyped(x.type) { x = check_operand(inout c, a.node, p.type) }
	if x.kind == .Invalid { return bad_arg(inout c, x) }
	name := describe(c, x)
	switch p.mode {
	case .Inout:
		if a.mode != .Inout { return wrong(inout c, p, a, e, "argument must be lent as `inout`", fmt.aprintf("write `inout %s`; the callee may modify it", name)) }
		if x.kind == .Slice && kind_of(c, x.type) == .Slice {
			// `inout buf[:]` lends the elements exclusively.
			base := c.exprs[x.a]
			of_slice := kind_of(c, base.type) == .Slice
			base_ok := is_exclusive_slice(c, base) if of_slice else require_mutable(inout c, a.node, base, "E0596", "borrow as `inout`")
			if !base_ok {
				if of_slice { error(inout c.sink, "E0596", a.span, "cannot lend a shared slice as `inout`", "a slice is a shared borrow of its elements") }
				return bad_arg(inout c, bad(c, a.node))
			}
			x.flag = true
		} else {
			if !require_mutable(inout c, a.node, x, "E0596", "borrow as `inout`") { return bad_arg(inout c, bad(c, a.node)) }
			if kind_of(c, x.type) == .Slice && !is_exclusive_slice(c, x) {
				help(error(inout c.sink, "E0596", a.span, "cannot lend a shared slice as `inout`", "a slice is a shared borrow of its elements"), inout c.sink, "slice the owner in the call: `inout owner[:]`")
				return bad_arg(inout c, bad(c, a.node))
			}
		}
		if x.type != p.type { return bad_arg(inout c, mismatch(inout c, x, p.type)) }
	case .Sink:
		if a.mode == .In || a.mode == .Inout { return wrong(inout c, p, a, e, "argument must be given away as `sink`", fmt.aprintf("write `sink %s`; the callee takes ownership", name)) }
		if a.mode == .None && is_place(c, x) && needs_drop(c, x.type) { return wrong(inout c, p, a, e, fmt.aprintf("moving `%s` into this call must be explicit", name), fmt.aprintf("write `sink %s`; it cannot be used afterwards", name)) }
		x = convert(inout c, x, p.type)
	case .None, .In:
		if a.mode == .Inout || a.mode == .Sink { return wrong(inout c, p, a, e, fmt.aprintf("argument is passed as `%s`, but the callee only borrows it", mode_name(a.mode)), fmt.aprintf("write `in %s`", name)) }
		x = convert(inout c, x, p.type)
		return Arg{expr = keep(inout c, x), mode = a.mode, span = a.span}
	}
	return Arg{expr = keep(inout c, x), mode = p.mode, span = a.span}
}

@(private)
slots_of :: proc(c: Checker, t: tree.Proc_Type) -> [dynamic]Slot {
	out: [dynamic]Slot
	for i in 0..<int(t.params.count) {
		f := field_at(c, t.params, i)
		if f.names.count == 0 { append(inout out, Slot{type = f.type, default = f.default_value}) }
		for j in 0..<int(f.names.count) {
			name := node(c, f.names, j)
			s := Slot{node = name, type = f.type, default = f.default_value}
			#partial switch x in data(c, name) {
			case tree.Ident:     s.name = x.name
			case tree.Poly_Type: s.name, s.binds = x.name, x.name
			}
			append(inout out, s)
		}
	}
	return out
}

// The slots of a declared procedure, whose signature may stand in another file.
@(private="file")
declared_slots :: proc(inout c: Checker, e: Entity_Id) -> [dynamic]Slot {
	saved := c.ctx
	c.ctx = c.entities[e].ctx
	slots := slots_of(c, signature(c, c.entities[e].lit))
	c.ctx = saved
	return slots
}

// The argument for each slot, zero where the default value is to be used.
@(private="file")
bind_arguments :: proc(inout c: Checker, n: Node_Id, given: List, e: Entity_Id, slots: []Slot) -> ([dynamic]Node_Id, bool) {
	wrong_count :: proc(inout c: Checker, n: Node_Id, count: int, e: Entity_Id, want: int) {
		name, span := c.entities[e].name, c.entities[e].span
		label(err(inout c, n, "E0061", fmt.aprintf("`%s` takes %d argument%s, but %d %s given", name, want, "" if want == 1 else "s", count, "was" if count == 1 else "were")), inout c.sink, span, "declared here")
	}
	out := make([dynamic]Node_Id, len(slots))
	next := 0
	for i in 0..<int(given.count) {
		arg := node(c, given, i)
		if fv, named := data(c, arg).(tree.Field_Value); named {
			name := name_of(c, fv.field)
			at := -1
			for s, j in slots { if name != "" && s.name == name { at = j } }
			if at < 0 || out[at] != 0 {
				callee := c.entities[e].name
				err(inout c, fv.field, "E0061", fmt.aprintf("`%s` has no such parameter, or it was given twice", callee))
				return out, false
			}
			out[at] = fv.value
			continue
		}
		if next >= len(slots) {
			wrong_count(inout c, n, int(given.count), e, len(slots))
			return out, false
		}
		out[next] = arg
		next += 1
	}
	for s, i in slots {
		if out[i] == 0 && s.default == 0 {
			wrong_count(inout c, n, int(given.count), e, len(slots))
			return out, false
		}
	}
	return out, true
}

// Generics: one checked instance per distinct set of type arguments.

@(private="file")
bound_in :: proc(env: []Binding, name: string) -> Type_Id {
	for b in env { if b.name == name { return b.type } }
	return 0
}

@(private="file")
given_here :: proc(order: []string, name: string) -> bool {
	for s in order { if s == name { return true } }
	return false
}

@(private="file")
bind_type :: proc(inout env: [dynamic]Binding, name: string, t: Type_Id) {
	for i in 0..<len(env) { if env[i].name == name { env[i].type = t; return } }
	append(inout env, Binding{name, t})
}

@(private="file")
instantiate_proc :: proc(inout c: Checker, n: Node_Id, e: Entity_Id, slots: []Slot, filled: []Node_Id, inout known: [dynamic]Expr) -> Inst_Id {
	callee := c.entities[e]
	home, here := callee.ctx, c.ctx
	env: [dynamic]Binding
	for i in 0..<int(home.env.count) { append(inout env, c.bindings[int(home.env.first)+i]) }
	order: [dynamic]string
	for s, i in slots {
		if s.binds != "" {
			_, is_typeid := tree.data(c.tree.files[home.file], s.type).(tree.Typeid_Type)
			if !is_typeid { unsupported(inout c, n, "compile-time value parameters"); return 0 }
			t := resolve_type(inout c, filled[i])
			if kind_of(c, t) == .Invalid { return 0 }
			bind_type(inout env, s.binds, t)
			append(inout order, s.binds)
			continue
		}
		if s.type == 0 || filled[i] == 0 { continue }
		c.ctx = home
		generic, mode := is_generic_type(c, s.type), slot_mode(c, s)
		c.ctx = here
		if !generic { continue }
		a := call_arg(inout c, filled[i])
		x := check_operand(inout c, referred(c, a.node) if a.is_ref && mode == .Inout else a.node, 0)
		if x.kind == .Invalid { return 0 }
		c.ctx = home
		// A number without a type takes the one that an earlier argument gave to this parameter.
		parameter := ""
		if poly, is_name := data(c, s.type).(tree.Poly_Type); is_name && poly.specialization == 0 { parameter = poly.name }
		if name, is_name := data(c, s.type).(tree.Ident); is_name { parameter = name.name }
		matched := is_untyped(x.type) && given_here(order[:], parameter) || infer(inout c, inout env, inout order, s.type, default_type(c, x.type), false)
		pattern := span_of(c, s.type)
		c.ctx = here
		if !matched {
			found := type_name(c, x.type)
			label(error(inout c.sink, "E0308", x.span, fmt.aprintf("argument of type `%s` does not match this generic parameter", found), "no `$T` makes the types equal"), inout c.sink, pattern, "parameter type")
			return 0
		}
		known[i] = x
	}
	types: [dynamic]Type_Id
	names: [dynamic]string
	for name in order {
		t := bound_in(env[:], name)
		append(inout types, t)
		append(inout names, type_name(c, t))
	}
	cname := bracket(c, callee.cname, types[:])
	if inst, ok := c.instances[cname]; ok {
		use_inst(inout c, inst)
		return inst
	}
	if too_many(inout c, n, callee) { return 0 }
	depth := c.insts[here.inst].depth+1 if here.inst != 0 else 1
	if depth > MAX_GENERIC {
		label(err(inout c, n, "E0275", fmt.aprintf("more than %d instantiations of generic procedures lead to one another", MAX_GENERIC), "each needs yet another one"), inout c.sink, callee.span, fmt.aprintf("while instantiating `%s`", callee.name))
		return 0
	}
	kept := keep_bindings(inout c, env[:])
	before := len(c.sink.items) // what is wrong for every `T` does not keep the bodies of the others from being checked
	c.ctx = home
	c.ctx.env = kept
	first := start_counting(inout c)
	t := resolve_signature(inout c, callee.lit.type, signature(c, callee.lit))
	if first { stop_counting(inout c) }
	c.ctx = here
	if len(c.sink.items) > before { return 0 }
	name := shown(fmt.aprintf("%s(%s)", callee.name, strings.join(names[:], ", ")))
	inst := add_inst(inout c, Proc_Inst{entity = e, pkg = callee.pkg, name = name, cname = cname, type = t, env = kept, lit = callee.lit, outer = home, span = callee.span, generic = true, depth = depth})
	c.instances[cname] = inst
	use_inst(inout c, inst)
	return inst
}

// The mode a parameter is declared with, before or after its colon.
@(private="file")
slot_mode :: proc(c: Checker, s: Slot) -> Mode {
	if s.type != 0 { if a, ok := mode_at(c, s.type); ok { return a.mode } }
	if s.node != 0 { if a, ok := mode_at(c, s.node); ok { return a.mode } }
	return .None
}

@(private)
is_generic_type :: proc(c: Checker, n: Node_Id) -> bool {
	#partial switch x in data(c, n) {
	case tree.Poly_Type:          return true
	case tree.Array_Type:         return is_generic_type(c, x.elem)
	case tree.Dynamic_Array_Type: return is_generic_type(c, x.elem)
	case tree.Map_Type:           return is_generic_type(c, x.key) || is_generic_type(c, x.value)
	case tree.Pointer_Type:       return is_generic_type(c, x.elem)
	case tree.Multi_Pointer_Type: return is_generic_type(c, x.elem)
	case tree.Call_Expr:          for i in 0..<int(x.args.count) { if is_generic_type(c, node(c, x.args, i)) { return true } }
	case tree.Proc_Type:          return is_generic(c, x)
	}
	return false
}

// Matches the shape of a parameter type against an argument type, binding each `$T` it meets.
// Parts without a `$T` are compared if `exact`, as the shape in `$T/shape` has to be: the ordinary
// argument check, which does it for the others afterwards, only sees the bound `T` then.
@(private="file")
infer :: proc(inout c: Checker, inout env: [dynamic]Binding, inout order: [dynamic]string, pattern: Node_Id, id: Type_Id, exact: bool) -> bool {
	if exact && !is_generic_type(c, pattern) {
		// What is bound so far is what this pattern means by `T`, whatever that is around the procedure.
		before := c.ctx.env
		c.ctx.env = keep_bindings(inout c, env[:])
		t := resolve_type(inout c, pattern)
		c.ctx.env = before
		return t == id
	}
	t := c.types.all[id]
	#partial switch p in data(c, pattern) {
	case tree.Poly_Type:
		if t.kind == .Invalid || t.kind == .Void || is_untyped(id) { return false }
		// A `T` of a procedure around this one is another.
		if old := bound_in(env[:], p.name); old != 0 && given_here(order[:], p.name) { if old != id { return false } } else {
			bind_type(inout env, p.name, id)
			append(inout order, p.name)
		}
		return p.specialization == 0 || infer(inout c, inout env, inout order, p.specialization, id, true)
	case tree.Array_Type:
		if p.len == 0 { return t.kind == .Slice && infer(inout c, inout env, inout order, p.elem, t.elem, exact) }
		if t.kind != .Array || !infer(inout c, inout env, inout order, p.elem, t.elem, exact) { return false }
		if !exact { return true }
		n := check_expr(inout c, p.len, T_INT)
		return n.kind == .Const_Int && w_cmp(n.int_val, wide(t.count)) == 0
	case tree.Map_Type:           return t.kind == .Map && infer(inout c, inout env, inout order, p.key, t.key, exact) && infer(inout c, inout env, inout order, p.value, t.elem, exact)
	case tree.Dynamic_Array_Type: return t.kind == .Dynamic && !t.text && infer(inout c, inout env, inout order, p.elem, t.elem, exact)
	case tree.Pointer_Type:       return t.kind == .Pointer && infer(inout c, inout env, inout order, p.elem, t.elem, exact)
	case tree.Multi_Pointer_Type: return t.kind == .Multi_Pointer && infer(inout c, inout env, inout order, p.elem, t.elem, exact)
	case tree.Call_Expr:
		e := entity_of(inout c, p.expr, true)
		if e == 0 || t.kind != .Struct || t.entity == 0 || origin(c, t.entity) != origin(c, e) || t.args.count != p.args.count { return false }
		for i in 0..<int(p.args.count) {
			a, arg := node(c, p.args, i), c.types.lists[int(t.args.first)+i]
			if !infer(inout c, inout env, inout order, a, arg, exact) { return false }
		}
	case tree.Proc_Type:
		slots := slots_of(c, p)
		if t.kind != .Proc || len(slots) != int(t.params.count) { return false }
		for s, i in slots {
			param := param_of(c.types, id, i).type
			if s.type != 0 && !infer(inout c, inout env, inout order, s.type, param, exact) { return false }
		}
		if p.results.count == 1 {
			result := field_at(c, p.results, 0)
			return infer(inout c, inout env, inout order, result.type, t.result, exact)
		}
	}
	return true
}

// Counts one more instantiation, unless there are so many already that there is no end to them, or none worth waiting
// for: with two that lead to two each, and so on, none of them is very deep.
@(private="file")
too_many :: proc(inout c: Checker, n: Node_Id, generic: Entity) -> bool {
	if c.made.endless { return true }
	c.made.generics += 1
	if c.made.generics <= MAX_INSTANCES && c.made.generated+(amount(c)-c.made.counted if c.made.counted >= 0 else 0) <= MAX_GENERATED { return false }
	c.made.endless = true
	what := fmt.aprintf("more than %d instantiations of generic procedures and types in one package", MAX_INSTANCES)
	if c.made.generics <= MAX_INSTANCES { what = fmt.aprintf("the instantiations of generic procedures and types in one package amount to more than %d expressions", MAX_GENERATED) }
	label(err(inout c, n, "E0275", sink what, "this one is too many"), inout c.sink, generic.span, fmt.aprintf("while instantiating `%s`", generic.name))
	return true
}

@(private)
origin :: proc(c: Checker, e: Entity_Id) -> Entity_Id {
	at := e
	for c.entities[at].alias_of != 0 { at = c.entities[at].alias_of }
	return at
}

@(private)
instantiate_struct :: proc(inout c: Checker, n: Node_Id, given: List, alias: Entity_Id) -> Type_Id {
	e := origin(c, alias)
	generic := c.entities[e]
	home, here := generic.ctx, c.ctx
	names: [dynamic]string
	c.ctx = home
	declared := struct_parameters(c, generic.expr, inout names)
	c.ctx = here
	if !declared { unsupported(inout c, n, "struct parameters other than `$T: typeid`"); return T_INVALID }
	if len(names) != int(given.count) {
		label(err(inout c, n, "E0107", fmt.aprintf("`%s` takes %d type arguments, but %d were given", generic.name, len(names), int(given.count))), inout c.sink, generic.span, "declared here")
		return T_INVALID
	}
	env: [dynamic]Binding
	args: [dynamic]Type_Id
	names_given: [dynamic]string
	for i in 0..<len(names) {
		t := resolve_type(inout c, node(c, given, i))
		if kind_of(c, t) == .Invalid { return T_INVALID }
		bind_type(inout env, names[i], t)
		append(inout args, t)
		append(inout names_given, type_name(c, t))
	}
	cname := bracket(c, generic.cname, args[:])
	if t, ok := c.types.by_cname[cname]; ok { return t }
	if c.made.too_deep || too_many(inout c, n, generic) { return T_INVALID }
	if c.made.structs >= MAX_GENERIC {
		c.made.too_deep = true
		label(err(inout c, n, "E0275", fmt.aprintf("more than %d instantiations of parametric types lead to one another", MAX_GENERIC), "each needs yet another one"), inout c.sink, generic.span, fmt.aprintf("while instantiating `%s`", generic.name))
		return T_INVALID
	}
	// The instance shares the declaration's identity, so inference can recognise it.
	generic.alias_of = e
	holder := add_entity(inout c, generic)
	kept := List{u32(len(c.types.lists)), u32(len(args))}
	for t in args { append(inout c.types.lists, t) }
	name := shown(fmt.aprintf("%s(%s)", generic.name, strings.join(names_given[:], ", ")))
	c.made.structs += 1
	c.ctx = home
	c.ctx.env = keep_bindings(inout c, env[:])
	first := start_counting(inout c)
	resolve_named_type(inout c, holder, generic.expr, name, cname, kept)
	if first { stop_counting(inout c) }
	c.ctx = here
	c.made.structs -= 1
	if c.made.structs == 0 { c.made.too_deep = false }
	return c.entities[holder].type
}

// The names of a parametric struct's parameters, unless one is not a type.
@(private="file")
struct_parameters :: proc(c: Checker, n: Node_Id, inout names: [dynamic]string) -> bool {
	x, _ := data(c, n).(tree.Struct_Type)
	for i in 0..<int(x.poly_params.count) {
		f := field_at(c, x.poly_params, i)
		for j in 0..<int(f.names.count) {
			p, ok := data(c, node(c, f.names, j)).(tree.Poly_Type)
			_, is_typeid := data(c, f.type).(tree.Typeid_Type)
			if !ok || !is_typeid { return false }
			append(inout names, p.name)
		}
	}
	return true
}

// Builtins.

@(private="file")
MANY :: 1 << 20

@(private="file")
check_builtin :: proc(inout c: Checker, n: Node_Id, given: List, e: Entity_Id, hint: Type_Id) -> Expr {
	span := span_of(c, n)
	b, name := c.entities[e].builtin, c.entities[e].name
	real := c.entities[e].real if c.entities[e].real != "" else name
	count :: proc(inout c: Checker, n: Node_Id, given: List, name: string, lo, hi: int) -> bool {
		if int(given.count) >= lo && int(given.count) <= hi { return true }
		err(inout c, n, "E0061", fmt.aprintf("wrong number of arguments to `%s`", name), fmt.aprintf("takes %d", lo) if lo == hi else fmt.aprintf("takes %d to %d", lo, hi))
		return false
	}
	for i in 0..<int(given.count) {
		a := node(c, given, i)
		if _, named := data(c, a).(tree.Field_Value); named { unsupported(inout c, a, "named arguments to built-in procedures"); return bad(c, n) }
	}
	make_expr :: proc(inout c: Checker, b: Builtin, t: Type_Id, span: Span, args: []Arg) -> Expr {
		return Expr{kind = .Builtin, builtin = b, type = t, span = span, args = keep_args(inout c, args)}
	}
	value :: proc(inout c: Checker, x: Expr) -> Arg { return Arg{expr = keep(inout c, x)} }
	borrow :: proc(inout c: Checker, n: Node_Id, want: Type_Id = 0) -> Arg {
		a := call_arg(inout c, n)
		x := check_operand(inout c, a.node, want)
		if x.kind != .Invalid && a.mode != .None && a.mode != .In {
			error(inout c.sink, "E0308", a.span, fmt.aprintf("argument is passed as `%s`, but it is only read here", mode_name(a.mode)), "expected `in`")
			x = bad(c, n)
		}
		if want != 0 { x = convert(inout c, x, want) }
		return Arg{expr = keep(inout c, x), mode = a.mode, span = a.span}
	}
	// The receiver of append, pop and clear.
	receiver :: proc(inout c: Checker, n: Node_Id, name: string, arrays, maps: bool) -> Arg {
		a := call_arg(inout c, n)
		if a.is_ref { a.mode, a.node = .Inout, referred(c, a.node) }
		x := check_operand(inout c, a.node, 0)
		if x.kind == .Invalid { return bad_arg(inout c, x) }
		if a.mode != .Inout {
			place := describe(c, x)
			help(error(inout c.sink, "E0308", a.span, fmt.aprintf("`%s` modifies its first argument", name), "parameter is `inout`"), inout c.sink, fmt.aprintf("write `inout %s`", place))
			return bad_arg(inout c, bad(c, n))
		}
		if !(arrays && kind_of(c, x.type) == .Dynamic) && !(maps && kind_of(c, x.type) == .Map) {
			what := "a `[dynamic]` array or a `map`" if arrays && maps else "a `map`" if maps else "a `[dynamic]` array"
			found := type_name(c, x.type)
			error(inout c.sink, "E0308", x.span, fmt.aprintf("`%s` needs %s, found `%s`", name, what, found), "not a map" if maps && !arrays else "not a dynamic array")
			return bad_arg(inout c, bad(c, n))
		}
		if !require_mutable(inout c, a.node, x, "E0596", "borrow as `inout`") { return bad_arg(inout c, bad(c, n)) }
		return Arg{expr = keep(inout c, x), mode = .Inout, span = a.span}
	}

	#partial switch b {
	case .Len, .Cap:
		if !count(inout c, n, given, name, 1, 1) { return bad(c, n) }
		a := borrow(inout c, node(c, given, 0))
		x := c.exprs[a.expr]
		if x.kind == .Invalid { return x }
		if kind_of(c, x.type) == .Array { return Expr{kind = .Const_Int, type = T_INT, span = span, int_val = wide(c.types.all[x.type].count)} }
		if x.kind == .Const_String && b == .Len { return Expr{kind = .Const_Int, type = T_INT, span = span, int_val = wide(len(x.str_val))} }
		#partial switch kind_of(c, x.type) {
		case .Dynamic, .Map:  return make_expr(inout c, b, T_INT, span, {a}) // of a map, the entries it has room for
		case .Slice, .String: if b == .Len { return make_expr(inout c, b, T_INT, span, {a}) }
		}
		found := type_name(c, x.type)
		err(inout c, n, "E0308", fmt.aprintf("`%s` does not apply to `%s`", name, found))
	case .Append:
		if !count(inout c, n, given, name, 2, MANY) { return bad(c, n) }
		args: [dynamic]Arg
		append(inout args, receiver(inout c, node(c, given, 0), name, true, false))
		to := c.exprs[args[0].expr]
		if to.kind == .Invalid { return to }
		list := c.types.all[to.type]
		for i in 1..<int(given.count) {
			at := node(c, given, i)
			if list.text && is_wide_rune(inout c, at) {
				help(err(inout c, at, "E0308", "this character takes more than one byte", "`append` adds one byte"), inout c.sink, "use `strings.write_rune` of `std:strings`")
				return bad(c, n)
			}
			a := call_arg(inout c, at)
			append(inout args, check_argument(inout c, Param{type = list.elem, mode = .Sink}, a, 0))
			if is_bad(c, args[i]) { return c.exprs[args[i].expr] }
		}
		return make_expr(inout c, b, T_VOID, span, args[:])
	case .Pop, .Clear:
		if !count(inout c, n, given, name, 1, 1) { return bad(c, n) }
		a := receiver(inout c, node(c, given, 0), name, true, b == .Clear)
		x := c.exprs[a.expr]
		if x.kind == .Invalid { return x }
		return make_expr(inout c, b, c.types.all[x.type].elem if b == .Pop else T_VOID, span, {a})
	case .Delete_Key:
		if !count(inout c, n, given, name, 2, 2) { return bad(c, n) }
		a := receiver(inout c, node(c, given, 0), name, false, true)
		x := c.exprs[a.expr]
		if x.kind == .Invalid { return x }
		key, elem := c.types.all[x.type].key, c.types.all[x.type].elem
		k := borrow(inout c, node(c, given, 1), T_STRING if key == T_OWNED else key)
		if is_bad(c, k) { return c.exprs[k.expr] }
		return make_expr(inout c, b, tuple_of(inout c, {key, elem}), span, {a, k})
	case .Clone:
		if !count(inout c, n, given, name, 1, 1) { return bad(c, n) }
		a := borrow(inout c, node(c, given, 0))
		x := c.exprs[a.expr]
		if x.kind == .Invalid { return x }
		t := x.type
		if kind_of(c, t) == .Slice { t = dynamic_of(inout c, c.types.all[t].elem) } else if kind_of(c, t) == .String { t = T_OWNED }
		owns := needs_drop(c, t)
		if !owns || contains(c.types, t, .Thread) {
			found := type_name(c, t)
			err(inout c, n, "E0308", fmt.aprintf("`clone` does not apply to `%s`", found), "a thread has one owner" if owns else "a plain value is copied by assigning it")
			return bad(c, n)
		}
		return make_expr(inout c, b, t, span, {a})
	case .Make:
		if !count(inout c, n, given, name, 1, 3) { return bad(c, n) }
		t := resolve_type(inout c, node(c, given, 0))
		kind := kind_of(c, t)
		if kind == .Invalid { return bad(c, n) }
		if kind == .Map && !count(inout c, n, given, name, 1, 2) { return bad(c, n) }
		if kind != .Dynamic && kind != .Map || c.types.all[t].text {
			found := type_name(c, t)
			help(err(inout c, n, "E0308", fmt.aprintf("`make` cannot create `%s`", found), "slices borrow; they never own memory" if kind == .Slice else ""), inout c.sink, "use `make([dynamic]T, len)`, which owns its elements")
			return bad(c, n)
		}
		args: [dynamic]Arg
		for i in 1..<int(given.count) {
			v := check_index_value(inout c, node(c, given, i))
			if v.kind == .Invalid { return v }
			append(inout args, Arg{expr = keep(inout c, v), span = v.span})
		}
		return make_expr(inout c, b, t, span, args[:])
	case .New:
		if !need_unsafe(inout c, n, fmt.aprintf("`%s`", name), "returns an owning raw pointer that nothing will free") || !count(inout c, n, given, name, 1, 1) { return bad(c, n) }
		first := node(c, given, 0)
		if real == "new_clone" {
			x := check_expr(inout c, first)
			if x.kind == .Invalid { return x }
			x = convert(inout c, x, default_type(c, x.type))
			if x.kind == .Invalid { return x }
			if has_borrow(c, x.type) || kind_of(c, x.type) == .Void || is_untyped(x.type) {
				found, borrows := type_name(c, x.type), has_borrow(c, x.type)
				err(inout c, first, "E0308", fmt.aprintf("`new_clone` does not apply to `%s`", found), "a borrow cannot be followed through a raw pointer" if borrows else "")
				return bad(c, n)
			}
			return make_expr(inout c, b, pointer_to(inout c, x.type), span, {Arg{expr = keep(inout c, x), mode = .Sink, span = x.span}})
		}
		t := resolve_type(inout c, first)
		if kind_of(c, t) == .Invalid { return bad(c, n) }
		return make_expr(inout c, b, pointer_to(inout c, t), span, {})
	case .Delete, .Free:
		if !count(inout c, n, given, name, 1, 1) { return bad(c, n) }
		a := call_arg(inout c, node(c, given, 0))
		x := check_operand(inout c, a.node, 0)
		if c.ctx.unsafe == 0 {
			d := err(inout c, n, "E0133", "manual deallocation is forbidden in safe code", fmt.aprintf("`%s` requires an `unsafe` block", name))
			help(d, inout c.sink, "remove this call: owned values are freed automatically when their scope ends")
			return bad(c, n)
		}
		if x.kind == .Invalid { return x }
		kind := kind_of(c, x.type)
		if b == .Delete && kind != .Dynamic && kind != .Map || b == .Free && kind != .Pointer && kind != .Rawptr {
			found := type_name(c, x.type)
			err(inout c, n, "E0308", fmt.aprintf("`%s` does not apply to `%s`", name, found))
			return bad(c, n)
		}
		return make_expr(inout c, b, T_VOID, span, {Arg{expr = keep(inout c, x), mode = .Sink, span = a.span}})
	case .Raw_Data:
		if !need_unsafe(inout c, n, "`raw_data`", "returns an untracked pointer") || !count(inout c, n, given, name, 1, 1) { return bad(c, n) }
		a := borrow(inout c, node(c, given, 0))
		x := c.exprs[a.expr]
		if x.kind == .Invalid { return x }
		#partial switch kind_of(c, x.type) {
		case .Slice, .Dynamic: return make_expr(inout c, b, multi_pointer_to(inout c, c.types.all[x.type].elem), span, {a})
		case .String:          return make_expr(inout c, b, multi_pointer_to(inout c, T_U8), span, {a})
		}
		found := type_name(c, x.type)
		err(inout c, n, "E0308", fmt.aprintf("`raw_data` does not apply to `%s`", found))
	case .Assert:
		if !count(inout c, n, given, name, 1, 2) { return bad(c, n) }
		cond := check_condition(inout c, node(c, given, 0))
		msg := Expr{kind = .Const_String, type = T_STRING, span = span}
		if given.count > 1 {
			msg = check_expr(inout c, node(c, given, 1), T_STRING)
			msg = convert(inout c, msg, T_STRING)
		}
		if cond.kind == .Invalid || msg.kind == .Invalid { return bad(c, n) }
		return make_expr(inout c, b, T_VOID, span, {value(inout c, cond), value(inout c, msg)})
	case .Panic, .Exit:
		if !count(inout c, n, given, name, 1, 1) { return bad(c, n) }
		want := T_STRING if b == .Panic else T_INT
		x := check_expr(inout c, node(c, given, 0), want)
		x = convert(inout c, x, want)
		if x.kind == .Invalid { return x }
		return make_expr(inout c, b, T_VOID, span, {value(inout c, x)})
	case .Min, .Max, .Abs:
		if b != .Abs && given.count == 1 && is_type(inout c, node(c, given, 0)) {
			t := resolve_type(inout c, node(c, given, 0))
			if kind_of(c, t) == .Int {
				lo, hi := int_range(c, t)
				return Expr{kind = .Const_Int, type = t, span = span, int_val = lo if b == .Min else hi}
			}
			if kind_of(c, t) != .Invalid {
				found := type_name(c, t)
				err(inout c, n, "E0308", fmt.aprintf("`%s` of type `%s`", name, found), "expected an integer type")
			}
			return bad(c, n)
		}
		if !count(inout c, n, given, name, 1 if b == .Abs else 2, 1 if b == .Abs else 2) { return bad(c, n) }
		x := check_expr(inout c, node(c, given, 0), hint)
		y := x
		if b != .Abs { y = check_expr(inout c, node(c, given, 1), hint) }
		t := unify_operands(inout c, n, inout x, inout y)
		if kind_of(c, t) == .Invalid { return bad(c, n) }
		constant := (x.kind == .Const_Int || x.kind == .Const_Float) && x.kind == y.kind
		if is_untyped(t) && !constant {
			t = default_type(c, t)
			x = convert(inout c, x, t)
			y = convert(inout c, y, t)
		}
		if !is_numeric(c, t) {
			found := type_name(c, t)
			err(inout c, n, "E0308", fmt.aprintf("`%s` does not apply to `%s`", name, found), "expected numbers")
			return bad(c, n)
		}
		if constant {
			out := x
			out.span = span
			if x.kind == .Const_Int {
				#partial switch b {
				case .Min: if int_cmp(inout c, x, y) > 0 { out = y }
				case .Max: if int_cmp(inout c, x, y) < 0 { out = y }
				case .Abs:
					out.int_val = w_abs(x.int_val)
					if x.ratio != 0 && x.flt_val < 0 {
						out = float_negate(inout c, x)
						out.kind = .Const_Int
						out = fit_large(c, out)
					}
				}
				out.type, out.span = t, span
				if is_untyped(t) || fits(c, out.int_val, t) { return out }
			} else {
				#partial switch b {
				case .Min: if float_cmp(c, x, y) >= 0 { out = y } // also if one is not a number, as by stock Odin
				case .Max: if float_cmp(c, x, y) <= 0 { out = y }
				case .Abs: if x.ratio != 0 && is_inf(x.flt_val) { if x.flt_val < 0 { out = float_negate(inout c, x) } } else { out.flt_val, out.ratio = math.f64_from_bits(math.f64_bits(x.flt_val)&(1<<63-1)), 0 } // rounded here, as by stock Odin
				}
				out.type, out.span = t, span
				return out
			}
		}
		if b == .Abs { return make_expr(inout c, b, t, span, {value(inout c, x)}) }
		return make_expr(inout c, b, t, span, {value(inout c, x), value(inout c, y)})
	case .Clamp:
		if !count(inout c, n, given, name, 3, 3) { return bad(c, n) }
		x := check_expr(inout c, node(c, given, 0), hint)
		lo := check_expr(inout c, node(c, given, 1), hint)
		hi := check_expr(inout c, node(c, given, 2), hint)
		t := unify_operands(inout c, n, inout x, inout lo)
		if kind_of(c, t) != .Invalid { t = unify_operands(inout c, n, inout x, inout hi) }
		if kind_of(c, t) != .Invalid { t = unify_operands(inout c, n, inout lo, inout hi) }
		if kind_of(c, t) == .Invalid { return bad(c, n) }
		if x.kind == lo.kind && lo.kind == hi.kind && (x.kind == .Const_Int || x.kind == .Const_Float) {
			out := x
			if x.kind == .Const_Int {
				if int_cmp(inout c, x, lo) < 0 { out = lo } else if int_cmp(inout c, x, hi) > 0 { out = hi }
			} else {
				if float_cmp(c, x, lo) < 0 { out = lo } else if float_cmp(c, x, hi) > 0 { out = hi }
			}
			out.type, out.span = t, span
			return out
		}
		t = default_type(c, t)
		x = convert(inout c, x, t)
		lo = convert(inout c, lo, t)
		hi = convert(inout c, hi, t)
		if x.kind == .Invalid || lo.kind == .Invalid || hi.kind == .Invalid { return bad(c, n) }
		if !is_numeric(c, t) {
			found := type_name(c, t)
			err(inout c, n, "E0308", fmt.aprintf("`clamp` does not apply to `%s`", found), "expected numbers")
			return bad(c, n)
		}
		return make_expr(inout c, b, t, span, {value(inout c, x), value(inout c, lo), value(inout c, hi)})
	case .Print, .Text: return check_print(inout c, n, given, real, b)
	case .Print_To:
		if !count(inout c, n, given, name, 1, MANY) { return bad(c, n) }
		return check_print(inout c, n, given, real, b)
	case .Spawn: return check_spawn(inout c, n, given)
	case .Join:
		if !count(inout c, n, given, name, 1, 1) { return bad(c, n) }
		handle := call_arg(inout c, node(c, given, 0))
		a := check_argument(inout c, Param{type = T_THREAD, mode = .Sink}, handle, 0)
		if is_bad(c, a) { return c.exprs[a.expr] }
		return make_expr(inout c, b, T_VOID, span, {a})
	}
	return bad(c, n)
}

// Whether `n` is a character constant outside of ASCII.
@(private="file")
is_wide_rune :: proc(inout c: Checker, n: Node_Id) -> bool {
	#partial switch x in data(c, n) {
	case tree.Paren_Expr: return is_wide_rune(inout c, x.expr)
	case tree.Basic_Lit, tree.Ident, tree.Selector_Expr:
		e := check_expr(inout c, n)
		return e.kind == .Const_Int && kind_of(c, e.type) == .Untyped_Rune && w_cmp(e.int_val, wide(0x80)) >= 0
	}
	return false
}

// What the runtime's buffers have room for.
@(private) MAX_WIDTH     :: 1024
@(private) MAX_PRECISION :: 100

// Where `sbprint` writes: a `[dynamic]u8`, or a builder, which is a struct with nothing but `buf: [dynamic]u8`.
@(private="file")
text_buffer :: proc(inout c: Checker, n: Node_Id, name: string) -> Arg {
	a := call_arg(inout c, n)
	if a.is_ref { a.mode, a.node = .Inout, referred(c, a.node) }
	x := check_operand(inout c, a.node, 0)
	if x.kind == .Invalid { return bad_arg(inout c, x) }
	if a.mode != .Inout {
		place := describe(c, x)
		help(error(inout c.sink, "E0308", a.span, fmt.aprintf("`%s` modifies its first argument", name), "parameter is `inout`"), inout c.sink, fmt.aprintf("write `inout %s`", place))
		return bad_arg(inout c, bad(c, n))
	}
	if !require_mutable(inout c, a.node, x, "E0596", "borrow as `inout`") { return bad_arg(inout c, bad(c, n)) }
	if kind_of(c, x.type) == .Struct && c.types.all[x.type].fields.count == 1 && field_of(c.types, x.type, 0).name == "buf" {
		x = Expr{kind = .Field, type = field_of(c.types, x.type, 0).type, span = x.span, a = keep(inout c, x)}
	}
	if x.type != dynamic_of(inout c, T_U8) {
		found := type_name(c, x.type)
		error(inout c.sink, "E0308", x.span, fmt.aprintf("`%s` writes to a `[dynamic]u8` or a `strings.Builder`, found `%s`", name, found), "not a text buffer")
		return bad_arg(inout c, bad(c, n))
	}
	return Arg{expr = keep(inout c, x), mode = .Inout, span = a.span}
}

@(private="file")
check_print :: proc(inout c: Checker, n: Node_Id, all: List, name: string, b: Builtin) -> Expr {
	args: [dynamic]Arg
	given := all
	if b == .Print_To {
		to := text_buffer(inout c, node(c, given, 0), name)
		if is_bad(c, to) { return c.exprs[to.expr] }
		append(inout args, to)
		given = List{given.first+1, given.count-1}
	}
	piece :: proc(inout c: Checker, inout args: [dynamic]Arg, text: string, span: Span) {
		if text != "" { append(inout args, Arg{expr = keep(inout c, Expr{kind = .Const_String, type = T_STRING, span = span, str_val = text})}) }
	}
	value :: proc(inout c: Checker, inout args: [dynamic]Arg, n: Node_Id, verb: u8, format: Format) -> bool {
		a := call_arg(inout c, n)
		x := check_operand(inout c, a.node, 0)
		if x.kind == .Invalid { return false }
		if a.mode != .None && a.mode != .In {
			error(inout c.sink, "E0308", a.span, "printing only reads its arguments", "expected `in`")
			return false
		}
		#partial switch kind_of(c, x.type) {
		case .Void, .Untyped_Nil, .Untyped_Zero, .Tuple:
			found := type_name(c, x.type)
			err(inout c, n, "E0308", fmt.aprintf("cannot print a value of type `%s`", found))
			return false
		}
		x = convert(inout c, x, default_type(c, x.type))
		if x.kind == .Invalid { return false }
		if x.kind != .Const_String && has_cstring(c, x.type) && !need_unsafe(inout c, n, "printing a `cstring`", "reads memory until it finds a zero byte") { return false }
		t, found := kind_of(c, x.type), type_name(c, x.type)
		ok := true
		switch verb {
		case 'd':           ok = t == .Int || t == .Rune || t == .Enum
		case 'x', 'X', 'o': ok = t == .Int || t == .Rune
		case 'c':           ok = t == .Int || t == .Rune
		case 's':           ok = t == .String || t == .Cstring || x.type == T_OWNED
		case 'f':           ok = t == .Float
		case 't':           ok = t == .Bool
		}
		if !ok {
			help(err(inout c, n, "E0658", fmt.aprintf("printing `%s` with `%%%c`: not supported by Safe Odin yet", found, rune(verb)), "unsupported"), inout c.sink, "use `%v`")
			return false
		}
		if format.zero && !is_numeric(c, x.type) || format.precision >= 0 && t != .Float {
			err(inout c, n, "E0658", fmt.aprintf("this format does not apply to `%s`: not supported by Safe Odin yet", found), "neither padded with zeros nor rounded" if t != .Float else "")
			return false
		}
		append(inout args, Arg{expr = keep(inout c, x), mode = a.mode, span = a.span, verb = verb, format = format})
		return true
	}
	span := span_of(c, n)
	formatted := strings.contains(name, "printf")
	if formatted {
		format := bad(c, n)
		if given.count > 0 { format = check_expr(inout c, node(c, given, 0), T_STRING) }
		if format.kind != .Const_String {
			if format.kind != .Invalid || given.count == 0 { err(inout c, n, "E0308", "the format must be a constant string", "needed to check the arguments") }
			return bad(c, n)
		}
		at := node(c, given, 0)
		next, start := 1, 0
		s := format.str_val
		for i := 0; i < len(s); i += 1 {
			if s[i] == '{' || s[i] == '}' {
				// A brace is written twice; one alone starts another kind of verb.
				if i+1 == len(s) || s[i+1] != s[i] { unsupported(inout c, at, "a single brace in a format (`{{` and `}}` print one)"); return bad(c, n) }
				piece(inout c, inout args, s[start:i+1], format.span)
				i += 1
				start = i + 1
				continue
			}
			if s[i] != '%' { continue }
			piece(inout c, inout args, s[start:i], format.span)
			i += 1
			f := Format{precision = -1}
			for ; i < len(s) && (s[i] == '-' || s[i] == '0'); i += 1 { if s[i] == '-' { f.left = true } else { f.zero = true } }
			number :: proc(s: string, inout i: int) -> int {
				n := 0
				for ; i < len(s) && s[i] >= '0' && s[i] <= '9'; i += 1 { n = min(n*10+int(s[i]-'0'), 1<<20) }
				return n
			}
			f.width = number(s, inout i)
			if i < len(s) && s[i] == '.' { i += 1; f.precision = number(s, inout i) }
			if f.left { f.zero = false }
			start = i + 1
			verb := s[i] if i < len(s) else 0
			if f.width > MAX_WIDTH || f.precision > MAX_PRECISION {
				err(inout c, at, "E0308", fmt.aprintf("a width is at most %d and a precision at most %d", MAX_WIDTH, MAX_PRECISION))
				return bad(c, n)
			}
			switch verb {
			case '%': piece(inout c, inout args, "%", format.span)
			case 'v', 'd', 's', 'f', 't', 'c', 'x', 'X', 'o':
				if next >= int(given.count) {
					err(inout c, n, "E0061", "the format names more values than were given", "missing argument")
					return bad(c, n)
				}
				if !value(inout c, inout args, node(c, given, next), verb, f) { return bad(c, n) }
				next += 1
			case:
				unsupported(inout c, at, "this format verb")
				return bad(c, n)
			}
		}
		if start <= len(s) { piece(inout c, inout args, s[start:], format.span) }
		if next < int(given.count) {
			err(inout c, node(c, given, next), "E0061", "argument is not used by the format", "extra argument")
			return bad(c, n)
		}
	} else {
		for i in 0..<int(given.count) { if !value(inout c, inout args, node(c, given, i), 'v', Format{precision = -1}) { return bad(c, n) } }
	}
	line := strings.has_suffix(name, "ln")
	return Expr{kind = .Builtin, builtin = b, type = T_OWNED if b == .Text else T_VOID, span = span, args = keep_args(inout c, args[:]), flag = name[0] == 'e', spaced = !formatted, index = 1 if line else 0}
}

// `thread.spawn(entry, args...)`: everything handed over must be owned by, or copied into, the new thread.
@(private="file")
check_spawn :: proc(inout c: Checker, n: Node_Id, given: List) -> Expr {
	if given.count == 0 {
		err(inout c, n, "E0061", "`spawn` needs a procedure to run")
		return bad(c, n)
	}
	first := node(c, given, 0)
	entry := check_expr(inout c, first)
	if entry.kind == .Invalid { return entry }
	type := c.types.all[entry.type]
	if type.kind != .Proc || kind_of(c, type.result) != .Void {
		err(inout c, first, "E0308", fmt.aprintf("a thread runs a procedure without results, found `%s`", type.name))
		return bad(c, n)
	}
	want := int(type.params.count)
	if want != int(given.count)-1 {
		err(inout c, n, "E0061", fmt.aprintf("the thread's procedure takes %d arguments, but %d were given", want, int(given.count)-1))
		return bad(c, n)
	}
	args: [dynamic]Arg
	append(inout args, Arg{expr = keep(inout c, entry), span = entry.span})
	reject :: proc(inout c: Checker, p: Param, a: Call_Arg, sink message: String, sink why: String) -> Expr {
		d := error(inout c.sink, "E0277", a.span, sink message, sink why)
		label(d, inout c.sink, p.span, "handed to the new thread here")
		help(d, inout c.sink, "move an owned value with `sink`, or pass a copy; share results by joining the thread")
		return invalid(a.span)
	}
	for i in 0..<want {
		p := param_of(c.types, entry.type, i)
		a := call_arg(inout c, node(c, given, i+1))
		if a.mode == .Inout || a.is_ref || p.mode == .Inout {
			return reject(inout c, p, a, "unsynchronized cross-thread access: `inout` state cannot be shared with a thread", "the spawning thread could access it at the same time")
		}
		// A constant's text outlives every thread.
		text := kind_of(c, p.type) == .String
		constant := text && a.mode == .None && check_operand(inout c, a.node, p.type).kind == .Const_String
		if !is_send(c, p.type) && !constant {
			name := type_name(c, p.type)
			return reject(inout c, p, a, fmt.aprintf("`%s` cannot be sent to another thread", name), "borrows and raw pointers are not `Send`" if !text else "a `string` is a borrow of someone's text; hand over a `String`")
		}
		if a.mode == .In || p.mode != .Sink && !is_scalar(c, p.type) {
			return reject(inout c, p, a, "unsynchronized cross-thread access: a borrow cannot be shared with a thread", "the borrow could outlive its owner")
		}
		arg := check_argument(inout c, p, a, 0)
		arg.mode = .Sink
		if is_bad(c, arg) { return c.exprs[arg.expr] }
		append(inout args, arg)
	}
	return Expr{kind = .Builtin, builtin = .Spawn, type = T_THREAD, span = span_of(c, n), args = keep_args(inout c, args[:])}
}
