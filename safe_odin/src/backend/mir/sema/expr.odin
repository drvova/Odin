package sema

import "std:fmt"
import "std:strings"
import "tree"

check_expr :: proc(inout c: Checker, n: Node_Id, hint: Type_Id = 0) -> Expr {
	if a, ok := mode_at(c, n); ok && !c.tree.files[c.ctx.file].annotations.arguments[span_of(c, n).start] {
		is_name := false
		#partial switch _ in data(c, n) {
		case tree.Ident, tree.Selector_Expr: is_name = true
		}
		if !(a.mode == .Sink && is_name) {
			error(inout c.sink, "E0308", a.span, "a borrow mode is only allowed on a procedure argument", "borrows cannot be stored or combined")
		}
	}
	return check_operand(inout c, n, hint)
}

// For call arguments, whose mode the caller has already looked at. An expression whose type is
// already known to be wrong counts as invalid itself, so that nobody complains about it again.
@(private)
check_operand :: proc(inout c: Checker, n: Node_Id, hint: Type_Id) -> Expr {
	if !enter(inout c, n) { return bad(c, n) }
	e := check_operand_value(inout c, n, hint)
	leave(inout c)
	return e if kind_of(c, e.type) != .Invalid || e.kind == .Invalid else bad(c, n)
}

// Checks an expression that has to become a `t`.
@(private="file")
check_as :: proc(inout c: Checker, n: Node_Id, t: Type_Id) -> Expr {
	e := check_expr(inout c, n, t)
	return convert(inout c, e, t)
}

@(private="file")
check_operand_value :: proc(inout c: Checker, n: Node_Id, hint: Type_Id) -> Expr {
	span := span_of(c, n)
	#partial switch x in data(c, n) {
	case tree.Paren_Expr:    return check_expr(inout c, x.expr, hint)
	case tree.Basic_Lit:     return check_literal(inout c, n, x)
	case tree.Ident:         return check_ident(inout c, n, x)
	case tree.Selector_Expr: return check_selector(inout c, n, x)
	case tree.Implicit_Selector_Expr:
		if hint == T_INVALID { return bad(c, n) } // what is wrong with the type was reported
		if hint == 0 || kind_of(c, hint) != .Enum {
			err(inout c, n, "E0282", fmt.aprintf("cannot tell which enum `.%s` belongs to", name_of(c, x.field)), "write the enum's name")
			return bad(c, n)
		}
		return enum_member(inout c, hint, x.field)
	case tree.Unary_Expr:  return check_unary(inout c, n, x, hint)
	case tree.Binary_Expr: return check_binary(inout c, n, x, hint)
	case tree.Call_Expr:   return check_call(inout c, n, x, hint)
	case tree.Comp_Lit:    return check_literal_value(inout c, n, x, hint)
	case tree.Index_Expr:  return check_index(inout c, n, x)
	case tree.Slice_Expr:  return check_slice(inout c, n, x)
	case tree.Deref_Expr:
		a := check_expr(inout c, x.expr)
		if a.kind == .Invalid { return a }
		if kind_of(c, a.type) != .Pointer {
			err(inout c, n, "E0614", fmt.aprintf("type `%s` cannot be dereferenced", type_name(c, a.type)), "not a pointer")
			return bad(c, n)
		}
		if !need_unsafe(inout c, n, "dereference of a raw pointer", "the borrow checker cannot prove this pointer valid") { return bad(c, n) }
		return Expr{kind = .Deref, type = c.types.all[a.type].elem, span = span, a = keep(inout c, a)}
	case tree.Type_Cast:
		if x.is_transmute && !need_unsafe(inout c, n, "`transmute`", "reinterprets the bits of a value") { return bad(c, n) }
		t := resolve_type(inout c, x.type)
		a := check_expr(inout c, x.expr, t)
		if a.kind == .Invalid || kind_of(c, t) == .Invalid { return bad(c, n) }
		if !x.is_transmute { return check_cast(inout c, n, a, t) }
		a = convert(inout c, a, default_type(c, a.type))
		if needs_drop(c, a.type) || needs_drop(c, t) || has_borrow(c, t) {
			err(inout c, n, "E0308", "`transmute` cannot create or consume owned values or borrows")
			return bad(c, n)
		}
		have, want := layout(c, a.type).size, layout(c, t).size
		if have != want {
			err(inout c, n, "E0512", fmt.aprintf("cannot transmute between types of different sizes: `%s` has %d bytes, `%s` has %d", type_name(c, a.type), have, type_name(c, t), want), "sizes differ")
			return bad(c, n)
		}
		return Expr{kind = .Transmute, type = t, span = span, a = keep(inout c, a)}
	case tree.Ternary_If_Expr:
		cond := check_condition(inout c, x.cond)
		a := check_expr(inout c, x.x, hint)
		b := check_expr(inout c, x.y, hint if hint != 0 else a.type)
		t := unify_operands(inout c, n, inout a, inout b)
		if kind_of(c, t) == .Invalid || cond.kind == .Invalid { return bad(c, n) }
		if is_untyped(t) {
			t = hint if hint != 0 else default_type(c, t)
			a = convert(inout c, a, t)
			b = convert(inout c, b, t)
		}
		first, test, second := keep(inout c, a), keep(inout c, cond), keep(inout c, b)
		return Expr{kind = .Ternary, type = t, span = span, a = first, b = test, c = second}
	case tree.Ternary_When_Expr:
		cond := check_expr(inout c, x.cond, T_BOOL)
		if cond.kind != .Const_Bool {
			if cond.kind != .Invalid { err(inout c, x.cond, "E0308", "`when` needs a constant condition", "not a constant boolean") }
			return bad(c, n)
		}
		return check_expr(inout c, x.x if cond.flag else x.y, hint)
	case tree.Or_Else_Expr:
		a := check_pair(inout c, x.x)
		if a.kind == .Invalid { return a }
		t := field_of(c.types, a.type, 0).type
		if a.kind == .Lookup && needs_drop(c, t) { return owned_in_map(inout c, x.x, t) }
		b := check_as(inout c, x.y, t)
		if b.kind == .Invalid { return b }
		value, other := keep(inout c, a), keep(inout c, b)
		return Expr{kind = .Or_Else, type = t, span = span, a = value, b = other}
	case tree.Or_Return_Expr: return check_or_return(inout c, n, x)
	case tree.Type_Assertion: return check_assertion(inout c, n, x, false)
	case tree.Proc_Lit:
		if is_generic(c, signature(c, x)) { unsupported(inout c, n, "generic procedure literals"); return bad(c, n) }
		name := fmt.aprintf("lit%d_%s", span.start, c.tree.files[c.ctx.file].name)
		cname := local_cname(c, name)
		inst, known := c.instances[cname] // an argument can be looked at twice: to infer `$T`, then to check it
		if !known {
			home := c.ctx
			home.defaulting = 0 // its body runs later, so what it calls there is no part of a default value
			symbol := strings.leak(sink cname)
			e := add_entity(inout c, Entity{kind = .Proc, name = "literal", cname = symbol, pkg = c.ctx.pkg, ctx = home, lit = x, span = span})
			resolve(inout c, e)
			inst = c.entities[e].inst
			c.instances[symbol] = inst
			use_inst(inout c, inst)
			check_defaults(inout c, e)
		}
		return Expr{kind = .Proc, type = c.insts[inst].type, span = span, inst = inst}
	case tree.Undef:
		err(inout c, n, "E0381", "uninitialized values are not allowed", "`---` leaves memory uninitialized")
		return bad(c, n)
	case tree.Load_Expr:   return Expr{kind = .Const_String, type = T_STRING, span = span, str_val = x.text}
	case tree.Unsupported: unsupported(inout c, n, String(x.what))
	case tree.Bad_Expr:    err(inout c, n, "E0001", "expected an expression", "incomplete") // the parser let it through
	case:
		if is_type(inout c, n) { err(inout c, n, "E0423", "expected a value, found a type", "a type cannot be used as a value") } else { unsupported(inout c, n, "this expression") }
	}
	return bad(c, n)
}

@(private)
check_condition :: proc(inout c: Checker, n: Node_Id) -> Expr { return check_as(inout c, n, T_BOOL) }

// The symbol of what is declared in a procedure, or of a literal outside of any. A subpackage may have the name of the
// procedure, so what is in there is told from what the procedure has by a word that is no name of anything.
@(private)
local_cname :: proc(c: Checker, name: string) -> String {
	owner := c.ctx.owner if c.ctx.owner != "" else c.insts[c.ctx.inst].cname if c.ctx.inst != 0 else ""
	if owner != "" { return fmt.aprintf("%s__in__%s", owner, component(name)) }
	return fmt.aprintf("%s__%s", c.infos[c.ctx.pkg].cname, component(name))
}

@(private)
use_inst :: proc(inout c: Checker, inst: Inst_Id) {
	user := c.ctx.inst
	if user != 0 { append(inout c.insts[user].deps, inst) } else { require_inst(inout c, c.ctx.pkg, inst) }
}

@(private="file")
check_ident :: proc(inout c: Checker, n: Node_Id, x: tree.Ident) -> Expr {
	if t := bound(c, x.name); t != 0 {
		err(inout c, n, "E0423", fmt.aprintf("expected a value, found type `%s`", type_name(c, t)), "a type cannot be used as a value")
		return bad(c, n)
	}
	before := error_count(c.sink)
	e := entity_of(inout c, n)
	if e == 0 {
		if error_count(c.sink) == before { undeclared(inout c, n, x.name) }
		return bad(c, n)
	}
	return entity_value(inout c, n, e)
}

@(private)
entity_value :: proc(inout c: Checker, n: Node_Id, id: Entity_Id) -> Expr {
	span := span_of(c, n)
	resolve(inout c, id)
	e := c.entities[id]
	switch e.kind {
	case .Local: return Expr{kind = .Local, type = c.locals[e.local].type, span = span, local = e.local}
	case .Const:
		v := c.exprs[e.value]
		v.span = span
		return v
	case .Global:
		if !e.read_only && c.ctx.unsafe == 0 {
			d := err(inout c, n, "E0277", fmt.aprintf("unsynchronized access to mutable global `%s`", e.name), "any thread could be writing to it")
			label(d, inout c.sink, e.span, "declared here")
			help(d, inout c.sink, "pass the state as an `inout` parameter, mark the global `@(rodata)`, or use an `unsafe` block")
			return bad(c, n)
		}
		return Expr{kind = .Global, type = e.type, span = span, global = id}
	case .Proc:
		if e.generic {
			err(inout c, n, "E0282", fmt.aprintf("generic procedure `%s` can only be called", e.name), "its type parameters are unknown here")
			return bad(c, n)
		}
		// Once it is a value, nothing tells it from a safe procedure any more.
		if e.is_foreign && !need_unsafe(inout c, n, fmt.aprintf("taking foreign procedure `%s` as a value", e.name), "C code is outside the compiler's guarantees") { return bad(c, n) }
		return Expr{kind = .Proc, type = e.type, span = span, inst = e.inst}
	case .Type:            err(inout c, n, "E0423", fmt.aprintf("expected a value, found type `%s`", e.name), "a type cannot be used as a value")
	case .Builtin:         err(inout c, n, "E0423", fmt.aprintf("`%s` can only be called", e.name), "built into the compiler")
	case .Import, .Bottom: err(inout c, n, "E0423", fmt.aprintf("package `%s` cannot be used as a value", e.name), "expected a value")
	case .None:
	}
	return bad(c, n)
}

@(private="file")
enum_member :: proc(inout c: Checker, t: Type_Id, field: Node_Id) -> Expr {
	name := name_of(c, field)
	for i in 0..<int(c.types.all[t].members.count) {
		m := member_of(c.types, t, i)
		if m.name == name { return Expr{kind = .Const_Int, type = t, span = span_of(c, field), int_val = m.value} }
	}
	err(inout c, field, "E0599", fmt.aprintf("enum `%s` has no member `%s`", type_name(c, t), name), "unknown member")
	return bad(c, field)
}

@(private="file")
check_selector :: proc(inout c: Checker, n: Node_Id, x: tree.Selector_Expr) -> Expr {
	if name := name_of(c, x.expr); name != "" {
		base := lookup(inout c, name, x.expr)
		if c.entities[base].kind == .Import || c.entities[base].kind == .Bottom {
			e := entity_of(inout c, n)
			return entity_value(inout c, n, e) if e != 0 else bad(c, n)
		}
	}
	if is_type(inout c, x.expr) {
		t := resolve_type(inout c, x.expr)
		if kind_of(c, t) == .Enum { return enum_member(inout c, t, x.field) }
		if kind_of(c, t) != .Invalid { err(inout c, n, "E0423", fmt.aprintf("type `%s` has no members", type_name(c, t)), "not an enum") }
		return bad(c, n)
	}
	base := check_expr(inout c, x.expr)
	if base.kind == .Invalid { return base }
	field := name_of(c, x.field)
	if kind_of(c, base.type) == .Pointer {
		if !need_unsafe(inout c, n, "field access through a raw pointer", "the borrow checker cannot prove this pointer valid") { return bad(c, n) }
		base = Expr{kind = .Deref, type = c.types.all[base.type].elem, span = base.span, a = keep(inout c, base)}
	}
	t := c.types.all[base.type]
	if t.kind == .Struct {
		for i in 0..<int(t.fields.count) {
			f := field_of(c.types, base.type, i)
			if f.name != field { continue }
			// Safe code may hold and pass on what C filled in, but not look at the pointers inside.
			if c.entities[t.entity].ctx.foreign_sig && has_raw(c, f.type) &&
				!need_unsafe(inout c, n, fmt.aprintf("access to raw pointer field `%s`", f.name), "raw pointers are not tracked by the borrow checker") { return bad(c, n) }
			return Expr{kind = .Field, type = f.type, span = span_of(c, n), a = keep(inout c, base), index = i}
		}
	}
	err(inout c, x.field, "E0609", fmt.aprintf("type `%s` has no field `%s`", t.name, field), "unknown field")
	return bad(c, n)
}

// Places.

is_place :: proc(c: Checker, e: Expr) -> bool {
	#partial switch e.kind {
	case .Local, .Global, .Deref: return true
	case .Field: return is_place(c, c.exprs[e.a])
	case .Index:
		holder := kind_of(c, c.exprs[e.a].type)
		return holder == .Slice || holder == .Multi_Pointer || is_place(c, c.exprs[e.a])
	}
	return false
}

// An `inout` slice parameter is the one slice that grants write access to its elements: its caller
// proved the borrow exclusive. Slices held in any other place are shared.
is_exclusive_slice :: proc(c: Checker, e: Expr) -> bool {
	return e.kind == .Local && kind_of(c, e.type) == .Slice && c.locals[e.local].mode == .Inout && c.locals[e.local].ref == .Mut
}

@(private)
place_mutable :: proc(c: Checker, e: Expr) -> (ok: bool, why: string) {
	#partial switch e.kind {
	case .Local:
		l := c.locals[e.local]
		switch l.ref {
		case .Mut:    return true, ""
		case .Shared: return false, l.why_not
		case .None:   return l.mutable, l.why_not
		}
	case .Global: return !c.entities[e.global].read_only, "it is `@(rodata)`"
	case .Deref:  return true, ""
	case .Field:  return place_mutable(c, c.exprs[e.a])
	case .Index:
		holder := c.exprs[e.a]
		#partial switch kind_of(c, holder.type) {
		case .Multi_Pointer: return true, ""
		case .String:        return false, "strings are immutable"
		case .Dynamic:       if c.types.all[holder.type].text { return false, "the bytes of a `String` are immutable" }
		case .Slice:
			if is_exclusive_slice(c, holder) { return true, "" }
			return false, "a slice is a shared borrow of its elements"
		}
		return place_mutable(c, holder)
	}
	return false, "it is a temporary value"
}

@(private)
describe :: proc(c: Checker, e: Expr) -> String {
	#partial switch e.kind {
	case .Local:  return String(c.locals[e.local].name)
	case .Global: return String(c.entities[e.global].name)
	case .Field:  return fmt.aprintf("%s.%s", describe(c, c.exprs[e.a]), field_of(c.types, c.exprs[e.a].type, e.index).name)
	case .Index:  return fmt.aprintf("%s[..]", describe(c, c.exprs[e.a]))
	case .Deref:  return fmt.aprintf("%s^", describe(c, c.exprs[e.a]))
	}
	return "value"
}

@(private)
root_local :: proc(c: Checker, e: Expr) -> Local_Id {
	at := e
	for at.kind == .Field || at.kind == .Index { at = c.exprs[at.a] }
	return at.local if at.kind == .Local else 0
}

@(private)
require_mutable :: proc(inout c: Checker, n: Node_Id, e: Expr, code, action: string) -> bool {
	if e.kind == .Invalid { return false }
	if !is_place(c, e) {
		err(inout c, n, code, fmt.aprintf("cannot %s a temporary value", action), "not a variable")
		return false
	}
	ok, why := place_mutable(c, e)
	if ok { return true }
	d := err(inout c, n, code, fmt.aprintf("cannot %s `%s`: %s", action, describe(c, e), why), "not mutable")
	if id := root_local(c, e); id != 0 {
		l := c.locals[id]
		label(d, inout c.sink, l.span, "declared here")
		if l.mode == .None || l.mode == .In {
			if strings.has_prefix(why, "a slice") { help(d, inout c.sink, "take the slice as an `inout` parameter to write through it") } else if l.why_not != "" { help(d, inout c.sink, "declare the parameter `inout`, or work on a copy") }
		}
	}
	return false
}

// Conversions.

@(private)
default_type :: proc(c: Checker, t: Type_Id) -> Type_Id {
	#partial switch kind_of(c, t) {
	case .Untyped_Int:   return T_INT
	case .Untyped_Float: return T_F64
	case .Untyped_Rune:  return T_RUNE
	}
	return t
}

@(private="file") invalid :: proc(span: Span) -> Expr { return Expr{kind = .Invalid, type = T_INVALID, span = span} }

@(private)
mismatch :: proc(inout c: Checker, e: Expr, want: Type_Id) -> Expr {
	w, have := c.types.all[want], c.types.all[e.type]
	d := error(inout c.sink, "E0308", e.span, fmt.aprintf("mismatched types: expected `%s`, found `%s`", w.name, have.name), fmt.aprintf("expected `%s`", w.name))
	if e.kind == .Or_Return && e.type == T_VOID { note(d, inout c.sink, "`or_return` took the only value") }
	if want == T_OWNED && have.kind == .String { help(d, inout c.sink, "make an owned copy with `clone(...)`") }
	if w.kind == .Slice && (have.kind == .Dynamic || have.kind == .Array) && have.elem == w.elem { help(d, inout c.sink, "take a slice of it with `[:]`") }
	if is_numeric(c, want) && is_numeric(c, e.type) { help(d, inout c.sink, fmt.aprintf("convert it explicitly with `%s(...)`", w.name)) }
	return invalid(e.span)
}

// The text of an owned `String`, borrowed from it.
@(private)
view :: proc(inout c: Checker, e: Expr) -> Expr {
	return Expr{kind = .Slice, type = T_STRING, span = e.span, a = keep(inout c, e)} if e.type == T_OWNED else e
}

// A string constant, or a choice between them. Where a `String` is expected, it stands for a new one.
@(private)
is_literal_text :: proc(c: Checker, e: Expr) -> bool {
	return e.kind == .Const_String || e.kind == .Ternary && is_literal_text(c, c.exprs[e.a]) && is_literal_text(c, c.exprs[e.c])
}

// A new `String` with the text `e`.
@(private)
owned_copy :: proc(inout c: Checker, e: Expr, span: Span) -> Expr {
	text := keep(inout c, e)
	return Expr{kind = .Builtin, builtin = .To_String, type = T_OWNED, span = span, args = keep_args(inout c, {Arg{expr = text, span = e.span}})}
}

// Implicit conversion of `e` to `t`; anything else is a type error.
@(private)
convert :: proc(inout c: Checker, e: Expr, t: Type_Id) -> Expr {
	want := c.types.all[t]
	if e.kind == .Invalid || want.kind == .Invalid { return invalid(e.span) }
	if e.type == t {
		if is_untyped(t) {
			error(inout c.sink, "E0282", e.span, fmt.aprintf("cannot infer a type for `%s`", want.name), "give the variable a type")
			return invalid(e.span)
		}
		return e
	}
	have := kind_of(c, e.type)
	if e.type == T_OWNED && want.kind == .String { return view(inout c, e) }
	if t == T_OWNED && is_literal_text(c, e) {
		if e.kind == .Const_String { return owned_copy(inout c, e, e.span) }
		a, b := c.exprs[e.a], c.exprs[e.c]
		a = convert(inout c, a, t)
		b = convert(inout c, b, t)
		first, second := keep(inout c, a), keep(inout c, b)
		return Expr{kind = .Ternary, type = t, span = e.span, a = first, b = e.b, c = second}
	}
	#partial switch have {
	case .Untyped_Zero: return Expr{kind = .Zero, type = t, span = e.span}
	case .Untyped_Nil:
		if has_nil(c, t) { return Expr{kind = .Zero, type = t, span = e.span} }
		return mismatch(inout c, e, t)
	case .Untyped_Int, .Untyped_Rune, .Untyped_Float:
		if want.kind != .Union { return convert_constant(inout c, e, t) }
	}
	if want.kind == .Union {
		from := default_type(c, e.type)
		best := -1
		for i in 0..<int(want.variants.count) { if variant_of(c.types, t, i) == from { best = i } }
		if best < 0 && is_untyped(e.type) {
			for i in 0..<int(want.variants.count) {
				v := variant_of(c.types, t, i)
				if best < 0 && (kind_of(c, v) == .Int && e.kind == .Const_Int && fits(c, e.int_val, v) || kind_of(c, v) == .Float) { best = i }
			}
		}
		if best >= 0 {
			value := convert(inout c, e, variant_of(c.types, t, best))
			return Expr{kind = .Wrap, type = t, span = e.span, a = keep(inout c, value), index = best}
		}
	}
	if e.kind == .Const_String && want.kind == .Cstring {
		out := e
		out.type = t
		return out
	}
	if want.kind == .Rawptr && (have == .Pointer || have == .Multi_Pointer) {
		return Expr{kind = .Cast, type = t, span = e.span, a = keep(inout c, e)}
	}
	return mismatch(inout c, e, t)
}

// Whether a `t` can be `nil`.
@(private)
has_nil :: proc(c: Checker, t: Type_Id) -> bool {
	#partial switch kind_of(c, t) {
	case .Dynamic, .Map, .Slice, .Proc: return true
	case .Union: return !c.types.all[t].no_nil
	}
	return is_raw(c, t)
}

// An untyped number as a `t`, which is no union.
@(private="file")
convert_constant :: proc(inout c: Checker, e: Expr, t: Type_Id) -> Expr {
	if e.kind != .Const_Int && e.kind != .Const_Float { return mismatch(inout c, e, t) }
	out := e
	out.type = t
	#partial switch kind_of(c, t) {
	case .Int, .Rune:
		if e.kind == .Const_Float {
			whole, ok := Wide{}, false
			if e.ratio != 0 { whole, ok = ratio_to_wide(c, e.ratio) } else if e.flt_val == truncate(e.flt_val) && abs(e.flt_val) <= 1e30 { whole, ok = w_from_f64(e.flt_val), true }
			if !ok { return mismatch(inout c, e, t) }
			out.kind, out.int_val, out.ratio = .Const_Int, whole, 0
		}
		if !fits(c, out.int_val, t) {
			text := w_text(out.int_val) if e.ratio == 0 else fmt.aprintf("%v", e.flt_val)
			error(inout c.sink, "E0308", e.span, fmt.aprintf("constant %s does not fit in `%s`", text, type_name(c, t)), "out of range")
			return invalid(e.span)
		}
		return out
	case .Float:
		v, ok := float_constant(c, e, t)
		if !ok {
			error(inout c.sink, "E0308", e.span, fmt.aprintf("constant does not fit in `%s`", type_name(c, t)), "out of range")
			return invalid(e.span)
		}
		out.kind, out.flt_val, out.ratio = .Const_Float, v, 0
		return out
	}
	return mismatch(inout c, e, t)
}

// Without the fraction, which no number from 2^53 on has.
@(private="file") truncate :: proc(v: f64) -> f64 { return f64(int(v)) if abs(v) < 9007199254740992.0 else v }

// `[]u8` or `[dynamic]u8`, as `kind` says.
@(private="file")
is_bytes :: proc(c: Checker, t: Type_Id, kind: Type_Kind) -> bool {
	return kind_of(c, t) == kind && c.types.all[t].elem == T_U8 && !c.types.all[t].text
}

@(private)
check_cast :: proc(inout c: Checker, n: Node_Id, a: Expr, t: Type_Id) -> Expr {
	want := kind_of(c, t)
	if a.kind == .Invalid || want == .Invalid { return bad(c, n) }
	if a.type == t { return a }
	if a.kind == .Const_Int && (want == .Int || want == .Rune) && is_untyped(a.type) || is_untyped(a.type) && want == .Float { return convert(inout c, a, t) }
	from := default_type(c, a.type)
	have := kind_of(c, from)
	span := span_of(c, n)
	if want == .String && from == T_OWNED { return view(inout c, a) }
	if want == .String && is_bytes(c, from, .Slice) { return Expr{kind = .Cast, type = t, span = span, a = keep(inout c, a)} }
	if t == T_OWNED && is_bytes(c, from, .Dynamic) || is_bytes(c, t, .Dynamic) && from == T_OWNED { return Expr{kind = .Transmute, type = t, span = span, a = keep(inout c, a)} }
	if t == T_OWNED && (have == .String || is_bytes(c, from, .Slice)) || (t == T_OWNED || want == .String) && have == .Cstring && a.kind != .Const_String {
		// C may change or free what it handed out, so its text is copied.
		if have == .Cstring && !need_unsafe(inout c, n, "reading a `cstring`", "reads memory until it finds a zero byte") { return bad(c, n) }
		return owned_copy(inout c, a, span)
	}
	if v, known := cast_constant(c, a, t); known {
		v.span = span
		return v
	}
	ok := (is_numeric(c, from) || have == .Enum || have == .Bool) && is_numeric(c, t) || is_integer(c, from) && want == .Enum
	if have == .Bool && want == .Float { ok = false }
	if is_raw(c, from) && is_raw(c, t) || is_raw(c, from) && type_name(c, t) == "uintptr" || type_name(c, from) == "uintptr" && is_raw(c, t) {
		if !need_unsafe(inout c, n, "a raw pointer cast", "the result's validity cannot be checked") { return bad(c, n) }
		ok = true
	}
	if !ok {
		if want == .Union || is_untyped(a.type) { return convert(inout c, a, t) }
		d := err(inout c, n, "E0605", fmt.aprintf("cannot convert `%s` to `%s`", type_name(c, a.type), type_name(c, t)), "invalid conversion")
		if want == .String && is_bytes(c, from, .Dynamic) { help(d, inout c.sink, "take a slice of it with `[:]`") }
		return bad(c, n)
	}
	b := a if !is_untyped(a.type) else convert(inout c, a, from)
	if b.kind == .Invalid { return b }
	return Expr{kind = .Cast, type = t, span = span, a = keep(inout c, b)}
}

// The value of a conversion between numbers, if it is known and representable.
@(private="file")
cast_constant :: proc(c: Checker, a: Expr, t: Type_Id) -> (Expr, bool) {
	want := kind_of(c, t)
	if a.kind != .Const_Int && a.kind != .Const_Float || !is_numeric(c, t) && want != .Enum { return Expr{}, false }
	out := a
	out.type = t
	if want == .Float {
		v, ok := float_constant(c, a, t)
		out.kind, out.flt_val, out.ratio = .Const_Float, v, 0
		return out, ok
	}
	if a.kind == .Const_Float && a.ratio != 0 && want != .Enum {
		whole, room := ratio_truncate(c, a.ratio)
		if !room { return Expr{}, false }
		out.kind, out.int_val, out.ratio = .Const_Int, whole, 0
	} else if a.kind == .Const_Float {
		if is_nan(a.flt_val) || abs(a.flt_val) > 1e30 || want == .Enum { return Expr{}, false }
		out.kind, out.int_val, out.ratio = .Const_Int, w_from_f64(a.flt_val), 0
	}
	return out, fits(c, out.int_val, t)
}

// The value a constant has once it is a `t`: rounded once, straight from what is written.
@(private="file")
float_constant :: proc(c: Checker, e: Expr, t: Type_Id) -> (v: f64, ok: bool) {
	single := c.types.all[t].bits == 32
	if e.kind == .Const_Float {
		rounded := round_ratio(c, e.ratio, single) if e.ratio != 0 else f64(f32(e.flt_val)) if single && !is_nan(e.flt_val) else e.flt_val
		return rounded, !is_inf(rounded) || e.ratio == 0 && is_inf(e.flt_val)
	}
	if e.ratio != 0 {
		rounded := round_ratio(c, e.ratio, single)
		return rounded, !is_inf(rounded)
	}
	return w_f32(e.int_val) if single else w_f64(e.int_val), true
}

// Operators.

@(private)
unify_operands :: proc(inout c: Checker, n: Node_Id, inout a: Expr, inout b: Expr) -> Type_Id {
	if a.kind == .Invalid || b.kind == .Invalid { return T_INVALID }
	x, y := a.type, b.type
	if x == y { return x }
	if x == T_OWNED && kind_of(c, y) == .String { a = view(inout c, a); return T_STRING }
	if y == T_OWNED && kind_of(c, x) == .String { b = view(inout c, b); return T_STRING }
	ux, uy := is_untyped(x), is_untyped(y)
	if ux && uy && is_numeric(c, x) && is_numeric(c, y) {
		rank :: proc(t: Type_Id) -> int { return 2 if t == T_UNTYPED_FLOAT else 1 if t == T_UNTYPED_RUNE else 0 }
		promote :: proc(inout c: Checker, e: Expr, t: Type_Id, exactly: bool) -> Expr {
			o := e
			o.type = t
			if t != T_UNTYPED_FLOAT || e.kind != .Const_Int { return o }
			if exactly { return exact_int(inout c, o) }
			o.kind, o.flt_val, o.ratio = .Const_Float, w_f64(e.int_val) if e.ratio == 0 else e.flt_val, 0
			return o
		}
		t := x if rank(x) >= rank(y) else y
		a = promote(inout c, a, t, b.ratio != 0)
		b = promote(inout c, b, t, a.ratio != 0)
		return t
	}
	if ux && !uy {
		a = convert(inout c, a, y)
		return a.type
	}
	if uy && !ux || b.kind == .Const_String && kind_of(c, x) == .Cstring {
		b = convert(inout c, b, x)
		return b.type
	}
	raw :: proc(k: Type_Kind) -> bool { return k == .Pointer || k == .Multi_Pointer }
	if x == T_RAWPTR && raw(kind_of(c, y)) || y == T_RAWPTR && raw(kind_of(c, x)) {
		a = convert(inout c, a, T_RAWPTR)
		b = convert(inout c, b, T_RAWPTR)
		return T_RAWPTR
	}
	d := err(inout c, n, "E0308", fmt.aprintf("mismatched operands: `%s` and `%s`", type_name(c, x), type_name(c, y)), "both sides must have the same type")
	if is_numeric(c, x) && is_numeric(c, y) { help(d, inout c.sink, fmt.aprintf("convert one side explicitly, e.g. `%s(...)`", type_name(c, x))) }
	return T_INVALID
}

@(private="file")
check_unary :: proc(inout c: Checker, n: Node_Id, x: tree.Unary_Expr, hint: Type_Id) -> Expr {
	span := span_of(c, n)
	if x.op == .And {
		a := check_expr(inout c, x.expr)
		if a.kind == .Invalid { return a }
		if c.ctx.unsafe == 0 {
			d := err(inout c, n, "E0133", "taking a raw address requires an `unsafe` block", "creates an untracked pointer")
			help(d, inout c.sink, fmt.aprintf("pass `in %s` or `inout %s` to lend it to a procedure", describe(c, a), describe(c, a)))
			return bad(c, n)
		}
		if !is_place(c, a) {
			err(inout c, n, "E0308", "cannot take the address of a temporary value", "not a variable")
			return bad(c, n)
		}
		type := pointer_to(inout c, a.type)
		return Expr{kind = .Address, type = type, span = span, a = keep(inout c, a)}
	}
	if x.expr == 0 { // the parser lets a lone operator through
		err(inout c, n, "E0001", fmt.aprintf("expected an operand after `%s`", tree.op_text(x.op)))
		return bad(c, n)
	}
	a := check_expr(inout c, x.expr, hint)
	if a.kind == .Invalid { return a }
	ok := false
	#partial switch x.op {
	case .Add, .Sub: ok = is_numeric(c, a.type) && kind_of(c, a.type) != .Rune
	case .Xor:       ok = is_integer(c, a.type)
	case .Not:       ok = kind_of(c, a.type) == .Bool
	}
	if !ok {
		err(inout c, n, "E0600", fmt.aprintf("operator `%s` cannot be applied to `%s`", tree.op_text(x.op), type_name(c, a.type)), "invalid operand")
		return bad(c, n)
	}
	if x.op == .Add { return a }
	out := a
	out.span = span
	#partial switch a.kind {
	case .Const_Bool: out.flag = !a.flag; return out
	case .Const_Float:
		out = float_negate(inout c, a)
		out.span = span
		return out
	case .Const_Int:
		if a.ratio != 0 {
			out = float_negate(inout c, a)
			out.kind, out.span = .Const_Int, span
			if x.op == .Sub { return fit_large(c, out) }
			err(inout c, n, "E0308", "constant expression overflows", "too large for any integer type")
			return bad(c, n)
		}
		out.int_val = w_neg(a.int_val) if x.op == .Sub else w_not(a.int_val)
		if is_untyped(a.type) || fits(c, out.int_val, a.type) { return out }
	}
	return Expr{kind = .Unary, type = a.type, span = span, a = keep(inout c, a), op = x.op}
}

@(private="file")
check_binary :: proc(inout c: Checker, n: Node_Id, x: tree.Binary_Expr, hint: Type_Id) -> Expr {
	op := x.op
	#partial switch op {
	case .Range_Half, .Range_Full:
		err(inout c, n, "E0308", "a range is only allowed in `for` and `case`", "not a value")
		return bad(c, n)
	case .In, .Not_In: return check_contains(inout c, n, x)
	}
	compares := op == .Cmp_Eq || op == .Not_Eq || op == .Lt || op == .Gt || op == .Lt_Eq || op == .Gt_Eq
	inner := 0 if compares else hint
	if shift, ok := data(c, unparen(c, x.left)).(tree.Binary_Expr); ok && (shift.op == .Shl || shift.op == .Shr) && op != .Shl && op != .Shr {
		// `1 << n & mask`: a constant that is shifted takes its type from the other operand.
		b := check_expr(inout c, x.right, inner)
		a := check_expr(inout c, x.left, b.type if b.kind != .Invalid && !is_untyped(b.type) else inner)
		return binary(inout c, n, op, a, b, inner)
	}
	a := check_expr(inout c, x.left, inner)
	if _, implicit := data(c, x.left).(tree.Implicit_Selector_Expr); implicit && a.kind == .Invalid { return a }
	b := check_expr(inout c, x.right, a.type if a.kind != .Invalid && !is_untyped(a.type) else inner)
	return binary(inout c, n, op, a, b, inner)
}

// `k in m` and `k not_in m`.
@(private="file")
check_contains :: proc(inout c: Checker, n: Node_Id, x: tree.Binary_Expr) -> Expr {
	m := check_expr(inout c, x.right)
	if m.kind == .Invalid { return m }
	if kind_of(c, m.type) != .Map {
		err(inout c, x.right, "E0308", fmt.aprintf("`%s` looks a key up in a map, found `%s`", tree.op_text(x.op), type_name(c, m.type)), "not a map")
		return bad(c, n)
	}
	k := lookup_key(inout c, x.left, m.type)
	if k.kind == .Invalid { return k }
	table, key := keep(inout c, m), keep(inout c, k)
	args := keep_args(inout c, {Arg{expr = table, span = m.span}, Arg{expr = key, span = k.span}})
	found := Expr{kind = .Builtin, builtin = .Contains, type = T_BOOL, span = span_of(c, n), args = args}
	if x.op == .In { return found }
	return Expr{kind = .Unary, type = T_BOOL, span = found.span, a = keep(inout c, found), op = .Not}
}

// A key to look up is only read, so text serves for a `String`.
@(private)
lookup_key :: proc(inout c: Checker, n: Node_Id, m: Type_Id) -> Expr {
	key := c.types.all[m].key
	return check_as(inout c, n, T_STRING if key == T_OWNED else key)
}

@(private)
owned_in_map :: proc(inout c: Checker, n: Node_Id, t: Type_Id) -> Expr {
	d := err(inout c, n, "E0507", fmt.aprintf("cannot move `%s` out of a map", type_name(c, t)), "the map would lose its value")
	help(d, inout c.sink, "test with `in` and borrow the value as `m[k]`, or take it out with `delete_key`")
	return bad(c, n)
}

@(private)
binary :: proc(inout c: Checker, n: Node_Id, op: Op, left, right: Expr, hint: Type_Id = 0) -> Expr {
	reject :: proc(inout c: Checker, n: Node_Id, op: Op, t: Type_Id) -> Expr {
		err(inout c, n, "E0369", fmt.aprintf("operator `%s` cannot be applied to `%s`", tree.op_text(op), type_name(c, t)), "invalid operands")
		return bad(c, n)
	}
	if left.kind == .Invalid || right.kind == .Invalid { return bad(c, n) }
	if op == .Shl || op == .Shr {
		if !is_integer(c, left.type) { return reject(inout c, n, op, left.type) }
		if !is_integer(c, right.type) { return reject(inout c, n, op, right.type) }
		return shift(inout c, n, op, left, right, hint)
	}
	span := span_of(c, n)
	a := view(inout c, left) // text is compared as text, whoever owns it
	b := view(inout c, right)
	t := unify_operands(inout c, n, inout a, inout b)
	if kind_of(c, t) == .Invalid { return bad(c, n) }

	ok := false
	result := t
	#partial switch op {
	case .Cmp_And, .Cmp_Or: ok = kind_of(c, t) == .Bool
	case .Cmp_Eq, .Not_Eq:
		result = T_BOOL
		#partial switch kind_of(c, t) {
		case .Bool, .Int, .Float, .Rune, .String, .Enum, .Untyped_Int, .Untyped_Float, .Untyped_Rune: ok = true
		case .Pointer, .Multi_Pointer, .Rawptr, .Cstring, .Proc: ok = true
		case .Union, .Dynamic, .Map, .Slice: ok = (a.kind == .Zero || b.kind == .Zero) && !c.types.all[t].no_nil // `== nil`
		}
	case .Lt, .Gt, .Lt_Eq, .Gt_Eq:
		result = T_BOOL
		ok = is_numeric(c, t) || kind_of(c, t) == .String || kind_of(c, t) == .Enum
	case .Add, .Sub, .Mul, .Quo: ok = is_numeric(c, t)
	case .Mod, .Mod_Mod, .And, .Or, .Xor, .And_Not: ok = is_integer(c, t)
	}
	if !ok { return reject(inout c, n, op, t) }
	if a.kind == b.kind && (a.kind == .Const_Int || a.kind == .Const_Float || a.kind == .Const_Bool || a.kind == .Const_String) {
		if v, known := fold(inout c, n, op, a, b, t); known {
			v.span = span
			return v
		}
	}
	if is_untyped(t) {
		a = convert(inout c, a, default_type(c, t))
		b = convert(inout c, b, default_type(c, t))
		if result == t { result = default_type(c, t) }
	}
	x, y := keep(inout c, a), keep(inout c, b)
	return Expr{kind = .Binary, type = result, span = span, a = x, b = y, op = op}
}

// `<<` and `>>` of integers.
@(private="file")
shift :: proc(inout c: Checker, n: Node_Id, op: Op, left, right: Expr, hint: Type_Id) -> Expr {
	a, b := left, right
	span := span_of(c, n)
	if b.kind == .Const_Int && w_negative(b.int_val) {
		err(inout c, n, "E0308", "negative shift count", "always panics")
		return bad(c, n)
	}
	if a.kind == .Const_Int && b.kind == .Const_Int && is_untyped(a.type) {
		out := a
		out.span = span
		by := w_int(b.int_val)
		overflows := by > 63 && !w_is_zero(a.int_val) || w_exceeds(a.int_val, wide_u64(1<<63))
		if b.ratio != 0 || a.ratio != 0 || op == .Shl && (overflows || w_exceeds(w_shl(a.int_val, min(by, 63)), Wide{1, 0})) {
			if b.ratio == 0 && w_cmp(b.int_val, wide(MAX_SHIFT)) <= 0 {
				if v, ok := large_shift(inout c, op, out, by); ok { return v }
			}
			err(inout c, n, "E0308", "constant shift overflows", "result is too large")
			return bad(c, n)
		}
		if op == .Shr { out.int_val = w_shr(a.int_val, min(by, 126)) } else {
			out.int_val = w_shl(a.int_val, min(by, 63))
		}
		return out
	}
	// An untyped operand takes the type of its context; what is shifted out is lost either way.
	if is_untyped(a.type) { a = convert(inout c, a, hint if kind_of(c, hint) == .Int else T_INT) }
	if is_untyped(b.type) { b = convert(inout c, b, T_INT) }
	if a.kind == .Const_Int && b.kind == .Const_Int && w_cmp(b.int_val, wide(64)) < 0 && !w_exceeds(a.int_val, wide(1<<62)) {
		by := w_int(b.int_val)
		v := w_shl(a.int_val, by) if op == .Shl else w_shr(a.int_val, by)
		if fits(c, v, a.type) { return Expr{kind = .Const_Int, type = a.type, span = span, int_val = v} }
	}
	x, y := keep(inout c, a), keep(inout c, b)
	return Expr{kind = .Binary, type = a.type, span = span, a = x, b = y, op = op}
}

@(private="file") boolean :: proc(v: bool) -> Expr { return Expr{kind = .Const_Bool, type = T_BOOL, flag = v} }

@(private="file")
compare :: proc(op: Op, a, b: $T) -> (Expr, bool) {
	#partial switch op {
	case .Cmp_Eq: return boolean(a == b), true
	case .Not_Eq: return boolean(a != b), true
	case .Lt:     return boolean(a < b), true
	case .Gt:     return boolean(a > b), true
	case .Lt_Eq:  return boolean(a <= b), true
	case .Gt_Eq:  return boolean(a >= b), true
	}
	return Expr{}, false
}

// Folds constants. Nothing is known of typed overflow and division by zero, which are left to the run-time semantics.
@(private="file")
fold :: proc(inout c: Checker, n: Node_Id, op: Op, a, b: Expr, t: Type_Id) -> (Expr, bool) {
	#partial switch a.kind {
	case .Const_String: return compare(op, a.str_val, b.str_val)
	case .Const_Bool:
		#partial switch op {
		case .Cmp_And: return boolean(a.flag && b.flag), true
		case .Cmp_Or:  return boolean(a.flag || b.flag), true
		case .Cmp_Eq:  return boolean(a.flag == b.flag), true
		case .Not_Eq:  return boolean(a.flag != b.flag), true
		}
	case .Const_Float:
		if a.ratio != 0 && b.ratio != 0 {
			if v, ok := compare(op, float_cmp(c, a, b), 0); ok { return v, true }
			v, ok := ratio_fold(inout c, op, a, b)
			return v, ok // it may be too large for now: `1.0e308 * 10 / 100`
		}
		if v, ok := compare(op, a.flt_val, b.flt_val); ok { return v, true }
		x := a.flt_val
		#partial switch op {
		case .Add: x += b.flt_val
		case .Sub: x -= b.flt_val
		case .Mul: x *= b.flt_val
		case .Quo: x /= b.flt_val
		}
		if c.types.all[t].bits == 32 { x = f64(f32(x)) }
		finite := !is_nan(x) && !is_inf(x)
		return Expr{kind = .Const_Float, type = t, flt_val = x}, finite || is_untyped(t) && !(op == .Quo && b.flt_val == 0)
	case .Const_Int: return fold_int(inout c, n, op, a, b, t)
	}
	return Expr{}, false
}

@(private="file")
fold_int :: proc(inout c: Checker, n: Node_Id, op: Op, a, b: Expr, t: Type_Id) -> (Expr, bool) {
	if v, ok := compare(op, int_cmp(inout c, a, b), 0); ok { return v, true }
	x, y := a.int_val, b.int_val
	v := x
	limit := wide_u64(1 << 63)
	if is_untyped(t) && (a.ratio != 0 || b.ratio != 0 || (op == .Add || op == .Sub || op == .Mul) && (w_exceeds(x, limit) || w_exceeds(y, limit))) && !((op == .Quo || op == .Mod || op == .Mod_Mod) && w_is_zero(y)) {
		if large, ok := large_fold(inout c, op, a, b); ok { return large, true }
		err(inout c, n, "E0308", "constant expression overflows", "too large for any integer type")
		return bad(c, n), true
	}
	#partial switch op {
	case .Add: v = w_add(x, y)
	case .Sub: v = w_sub(x, y)
	case .Mul:
		if w_exceeds(x, limit) || w_exceeds(y, limit) { return Expr{}, false }
		v = w_mul(x, y)
	case .Quo, .Mod, .Mod_Mod:
		if w_is_zero(y) {
			if !is_untyped(t) { return Expr{}, false }
			err(inout c, n, "E0308", "constant division by zero", "always panics")
			return bad(c, n), true
		}
		if w_cmp(y, wide(-1)) == 0 && !is_untyped(t) && !fits(c, w_neg(x), t) { return Expr{}, false } // left to panic
		quotient, remainder := w_div(x, y)
		v = quotient if op == .Quo else remainder
		if op == .Mod_Mod && !w_is_zero(v) && w_negative(v) != w_negative(y) { v = w_add(v, y) }
	case .And:     v = w_and(x, y)
	case .Or:      v = w_or(x, y)
	case .Xor:     v = w_xor(x, y)
	case .And_Not: v = w_and(x, w_not(y))
	}
	if !is_untyped(t) && !fits(c, v, t) { return Expr{}, false }
	if is_untyped(t) && w_exceeds(v, Wide{1, 0}) { return large_fold(inout c, op, a, b) }
	return Expr{kind = .Const_Int, type = t, int_val = v}, true
}

@(private)
check_index_value :: proc(inout c: Checker, n: Node_Id) -> Expr {
	i := check_expr(inout c, n, T_INT)
	if i.kind == .Invalid { return i }
	if is_untyped(i.type) { return convert(inout c, i, T_INT) }
	if kind_of(c, i.type) != .Int { return mismatch(inout c, i, T_INT) }
	return i
}

@(private="file")
check_index :: proc(inout c: Checker, n: Node_Id, x: tree.Index_Expr) -> Expr {
	a := check_expr(inout c, x.expr)
	holder := c.types.all[a.type]
	if holder.kind == .Map {
		k := lookup_key(inout c, x.index, a.type)
		if k.kind == .Invalid { return k }
		table, key := keep(inout c, a), keep(inout c, k)
		return Expr{kind = .Index, type = holder.elem, span = span_of(c, n), a = table, b = key}
	}
	if a.kind == .Invalid {
		check_expr(inout c, x.index)
		return bad(c, n)
	}
	i := check_index_value(inout c, x.index)
	if i.kind == .Invalid { return bad(c, n) }
	t := holder.elem
	#partial switch holder.kind {
	case .Array:
		if i.kind == .Const_Int && (w_negative(i.int_val) || w_cmp(i.int_val, wide(holder.count)) >= 0) {
			error(inout c.sink, "E0308", i.span, fmt.aprintf("index %s is out of bounds for `%s`", w_text(i.int_val), holder.name), "always panics")
			return bad(c, n)
		}
	case .Slice, .Dynamic:
	case .String: t = T_U8
	case .Multi_Pointer:
		if !need_unsafe(inout c, n, "indexing a multi-pointer", "its length is unknown, so this cannot be bounds-checked") { return bad(c, n) }
	case:
		err(inout c, n, "E0608", fmt.aprintf("cannot index into `%s`", holder.name), "not indexable")
		return bad(c, n)
	}
	list, index := keep(inout c, a), keep(inout c, i)
	return Expr{kind = .Index, type = t, span = span_of(c, n), a = list, b = index}
}

@(private="file")
check_slice :: proc(inout c: Checker, n: Node_Id, x: tree.Slice_Expr) -> Expr {
	a := check_expr(inout c, x.expr)
	ok := a.kind != .Invalid
	ends: [2]Expr_Id // zero if left out
	for end, i in ([2]Node_Id{x.low, x.high}) {
		if end == 0 { continue }
		v := check_index_value(inout c, end)
		if v.kind == .Invalid { ok = false }
		ends[i] = keep(inout c, v)
	}
	if !ok { return bad(c, n) }
	t := a.type
	holder := c.types.all[t]
	#partial switch holder.kind {
	case .Array, .Dynamic: t = slice_of(inout c, holder.elem) if !holder.text else T_STRING
	case .Slice, .String:
	case .Multi_Pointer:
		if !need_unsafe(inout c, n, "slicing a multi-pointer", "its length is unknown") { return bad(c, n) }
		if ends[1] == 0 {
			err(inout c, n, "E0308", "slicing a multi-pointer needs an upper bound", "length unknown")
			return bad(c, n)
		}
		t = slice_of(inout c, holder.elem)
	case:
		err(inout c, n, "E0608", fmt.aprintf("cannot slice `%s`", holder.name), "not sliceable")
		return bad(c, n)
	}
	return Expr{kind = .Slice, type = t, span = span_of(c, n), a = keep(inout c, a), b = ends[0], c = ends[1]}
}

@(private)
check_literal_value :: proc(inout c: Checker, n: Node_Id, x: tree.Comp_Lit, hint: Type_Id) -> Expr {
	span := span_of(c, n)
	count := int(x.elems.count)
	id := hint
	if x.type != 0 {
		counted := false
		if at, ok := data(c, x.type).(tree.Array_Type); ok && at.len != 0 {
			if u, is_unary := data(c, at.len).(tree.Unary_Expr); is_unary && u.op == .Question {
				counted = true
				elem := resolve_type(inout c, at.elem)
				id = array_of(inout c, elem, count) if kind_of(c, elem) != .Invalid else T_INVALID
			}
		}
		if !counted { id = resolve_type(inout c, x.type) }
	}
	if id == 0 {
		if count == 0 { return Expr{kind = .Zero, type = T_UNTYPED_ZERO, span = span} }
		err(inout c, n, "E0282", "cannot infer the type of this literal", "write the type before `{`")
		return bad(c, n)
	}
	t := c.types.all[id]
	if t.kind == .Invalid { return bad(c, n) }
	if count == 0 { return Expr{kind = .Zero, type = id, span = span} }
	#partial switch t.kind {
	case .Struct: return check_struct_literal(inout c, n, x, id)
	case .Map:
		keys, list: [dynamic]Expr_Id
		ok := true
		for i in 0..<count {
			elem := node(c, x.elems, i)
			fv, keyed := data(c, elem).(tree.Field_Value)
			if !keyed { err(inout c, elem, "E0308", "an entry of a map is written as `key = value`", "no key"); return bad(c, n) }
			k := check_as(inout c, fv.field, t.key)
			v := check_as(inout c, fv.value, t.elem)
			append(inout keys, keep(inout c, k))
			append(inout list, keep(inout c, v))
			ok = ok && k.kind != .Invalid && v.kind != .Invalid
		}
		if !ok { return bad(c, n) }
		all_keys, all_values := keep_links(inout c, keys[:]), keep_links(inout c, list[:])
		return Expr{kind = .Aggregate, type = id, span = span, keys = all_keys, list = all_values}
	case .Array, .Slice, .Dynamic:
		if t.text { break }
		if t.kind == .Array && count != t.count {
			err(inout c, n, "E0308", fmt.aprintf("`%s` needs %d elements, found %d", t.name, t.count, count), "wrong number of elements")
			return bad(c, n)
		}
		list: [dynamic]Expr_Id
		ok := true
		for i in 0..<count {
			elem := node(c, x.elems, i)
			if _, keyed := data(c, elem).(tree.Field_Value); keyed { unsupported(inout c, elem, "indexed array elements"); return bad(c, n) }
			v := check_as(inout c, elem, t.elem)
			append(inout list, keep(inout c, v))
			ok = ok && v.kind != .Invalid
		}
		return Expr{kind = .Aggregate, type = id, span = span, list = keep_links(inout c, list[:])} if ok else bad(c, n)
	}
	err(inout c, n, "E0308", fmt.aprintf("`%s` cannot be written as a literal with elements", t.name))
	return bad(c, n)
}

// The literal has at least one element.
@(private="file")
check_struct_literal :: proc(inout c: Checker, n: Node_Id, x: tree.Comp_Lit, id: Type_Id) -> Expr {
	name := type_name(c, id)
	count, fields := int(x.elems.count), int(c.types.all[id].fields.count)
	list := make([dynamic]Expr_Id, fields)
	order: [dynamic]int // as they are written
	_, named := data(c, node(c, x.elems, 0)).(tree.Field_Value)
	ok := true
	for i in 0..<count {
		elem := node(c, x.elems, i)
		index, value := i, elem
		fv, is_named := data(c, elem).(tree.Field_Value)
		if is_named != named {
			err(inout c, elem, "E0308", "cannot mix named and positional fields")
			return bad(c, n)
		}
		if is_named {
			index, value = -1, fv.value
			wanted := name_of(c, fv.field)
			for j in 0..<fields { if field_of(c.types, id, j).name == wanted { index = j } }
			if index < 0 {
				err(inout c, fv.field, "E0560", fmt.aprintf("struct `%s` has no such field", name), "unknown field")
				ok = false
				continue
			}
			if list[index] != 0 { err(inout c, fv.field, "E0062", "field given twice", "duplicate") }
		}
		if index >= fields {
			err(inout c, elem, "E0308", fmt.aprintf("too many values for struct `%s`", name))
			return bad(c, n)
		}
		v := check_as(inout c, value, field_of(c.types, id, index).type)
		list[index] = keep(inout c, v)
		append(inout order, index)
		ok = ok && v.kind != .Invalid
	}
	if !named && count != fields {
		err(inout c, n, "E0308", fmt.aprintf("struct `%s` has %d fields, but %d values were given", name, fields, count), "name the fields to leave some out")
		ok = false
	}
	return Expr{kind = .Aggregate, type = id, span = span_of(c, n), list = keep_links(inout c, list[:]), order = keep_order(inout c, order[:])} if ok else bad(c, n)
}

// `x.(T)` and `x.?`. The two-value form is always safe; the one-value form of `.(T)` would read one
// variant while ignoring the others, so it is rejected, and `.?` carries a run-time nil check.
@(private="file")
check_assertion :: proc(inout c: Checker, n: Node_Id, x: tree.Type_Assertion, pair: bool) -> Expr {
	a := check_expr(inout c, x.expr)
	if a.kind == .Invalid { return a }
	from := c.types.all[a.type]
	variants := int(from.variants.count)
	if from.kind != .Union {
		err(inout c, n, "E0308", fmt.aprintf("type assertion on `%s`, which is not a union", from.name), "expected a union")
		return bad(c, n)
	}
	span := span_of(c, n)
	index := -1
	is_question := false
	if u, ok := data(c, x.type).(tree.Unary_Expr); ok && u.op == .Question {
		is_question = true
		if variants != 1 {
			err(inout c, n, "E0308", fmt.aprintf("`.?` needs a union with exactly one variant; `%s` has %d", from.name, variants))
			return bad(c, n)
		}
		index = 0
	} else {
		t := resolve_type(inout c, x.type)
		if kind_of(c, t) == .Invalid { return bad(c, n) }
		for i in 0..<variants { if variant_of(c.types, a.type, i) == t { index = i } }
		if index < 0 {
			err(inout c, x.type, "E0308", fmt.aprintf("`%s` is not a variant of `%s`", type_name(c, t), from.name), "not a variant")
			return bad(c, n)
		}
	}
	t := variant_of(c.types, a.type, index)
	if needs_drop(c, t) {
		d := err(inout c, n, "E0507", fmt.aprintf("cannot move `%s` out of a union", type_name(c, t)), "the union would lose its value")
		help(d, inout c.sink, "borrow it with `switch v in ... { case T: ... }`")
		return bad(c, n)
	}
	if pair {
		type := tuple_of(inout c, {t, T_BOOL})
		return Expr{kind = .Assert, type = type, span = span, a = keep(inout c, a), index = index}
	}
	if is_question { return Expr{kind = .Unwrap, type = t, span = span, a = keep(inout c, a), index = index} }
	rest: strings.Builder
	for i in 0..<variants {
		if i == index { continue }
		fmt.sbprintf(inout rest, "%s`%s`", ", " if len(rest.buf) > 0 else "", type_name(c, variant_of(c.types, a.type, i)))
	}
	if len(rest.buf) == 0 { strings.write_string(inout rest, "nil") }
	d := err(inout c, n, "E0004", fmt.aprintf("reading variant `%s` of `%s` without handling the others", type_name(c, t), from.name), fmt.aprintf("not covered: %s", strings.to_string(rest)))
	if from.entity != 0 { label(d, inout c.sink, c.entities[from.entity].span, "union declared here") }
	help(d, inout c.sink, "use `switch v in x { ... }`, or `v, ok := x.(T)` and test `ok`")
	return bad(c, n)
}

// What may come with an `ok` flag: a type assertion and an element of a map do here.
@(private)
check_optional :: proc(inout c: Checker, n: Node_Id) -> Expr {
	inner := unparen(c, n)
	if ta, ok := data(c, inner).(tree.Type_Assertion); ok { return check_assertion(inout c, inner, ta, true) }
	e := check_expr(inout c, n)
	if e.kind != .Index || kind_of(c, c.exprs[e.a].type) != .Map { return e }
	return Expr{kind = .Lookup, type = tuple_of(inout c, {e.type, T_BOOL}), span = e.span, a = e.a, b = e.b}
}

// An expression used where a (value, bool) pair is wanted.
@(private)
check_pair :: proc(inout c: Checker, n: Node_Id) -> Expr {
	e := check_optional(inout c, n)
	if e.kind == .Invalid { return e }
	if kind_of(c, e.type) != .Tuple || c.types.all[e.type].fields.count != 2 || field_of(c.types, e.type, 1).type != T_BOOL {
		err(inout c, n, "E0308", fmt.aprintf("expected a value with an `ok` flag, found `%s`", type_name(c, e.type)), "expected `(T, bool)`")
		return bad(c, n)
	}
	return e
}
