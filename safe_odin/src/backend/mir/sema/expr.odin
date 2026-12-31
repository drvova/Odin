package sema

import "core:fmt"
import "core:math"
import "core:strings"
import "tree"

check_expr :: proc(ctx: ^Ctx, n: Node_Id, hint: ^Type = nil) -> ^Expr {
	if a, ok := tree.mode_at(ctx.file, n); ok && !ctx.file.annotations.arguments[span_of(ctx, n).start] {
		is_name := false
		#partial switch _ in data(ctx, n) {
		case tree.Ident, tree.Selector_Expr: is_name = true
		}
		if !(a.mode == .Sink && is_name) {
			error(ctx.c.sink, "E0308", a.span, "a borrow mode is only allowed on a procedure argument", "borrows cannot be stored or combined")
		}
	}
	return check_operand(ctx, n, hint)
}

// For call arguments, whose mode the caller has already looked at. An expression whose type is
// already known to be wrong counts as invalid itself, so that nobody complains about it again.
@(private)
check_operand :: proc(ctx: ^Ctx, n: Node_Id, hint: ^Type) -> ^Expr {
	if !enter(ctx, n) { return bad(ctx, n) }
	defer leave(ctx)
	e := check_operand_value(ctx, n, hint)
	return e if e.type.kind != .Invalid || e.kind == .Invalid else bad(ctx, n)
}

@(private)
check_operand_value :: proc(ctx: ^Ctx, n: Node_Id, hint: ^Type) -> ^Expr {
	span := span_of(ctx, n)
	#partial switch x in data(ctx, n) {
	case tree.Paren_Expr:    return check_expr(ctx, x.expr, hint)
	case tree.Basic_Lit:     return check_literal(ctx, n, x)
	case tree.Ident:         return check_ident(ctx, n, x)
	case tree.Selector_Expr: return check_selector(ctx, n, x)
	case tree.Implicit_Selector_Expr:
		if hint == nil || hint.kind != .Enum {
			err(ctx, n, "E0282", fmt.aprintf("cannot tell which enum `.%s` belongs to", name_of(ctx, x.field)), "write the enum's name")
			return bad(ctx, n)
		}
		return enum_member(ctx, hint, x.field)
	case tree.Unary_Expr:    return check_unary(ctx, n, x, hint)
	case tree.Binary_Expr:   return check_binary(ctx, n, x, hint)
	case tree.Call_Expr:     return check_call(ctx, n, x, hint)
	case tree.Comp_Lit:      return check_literal_value(ctx, n, x, hint)
	case tree.Index_Expr:    return check_index(ctx, n, x)
	case tree.Slice_Expr:    return check_slice(ctx, n, x)
	case tree.Deref_Expr:
		a := check_expr(ctx, x.expr)
		if a.kind == .Invalid { return a }
		if a.type.kind != .Pointer {
			err(ctx, n, "E0614", fmt.aprintf("type `%s` cannot be dereferenced", a.type.name), "not a pointer")
			return bad(ctx, n)
		}
		if !need_unsafe(ctx, n, "dereference of a raw pointer", "the borrow checker cannot prove this pointer valid") { return bad(ctx, n) }
		return new_clone(Expr{kind = .Deref, type = a.type.elem, span = span, a = a})
	case tree.Type_Cast:
		if x.is_transmute && !need_unsafe(ctx, n, "`transmute`", "reinterprets the bits of a value") { return bad(ctx, n) }
		t := resolve_type(ctx, x.type)
		a := check_expr(ctx, x.expr, t)
		if a.kind == .Invalid || t.kind == .Invalid { return bad(ctx, n) }
		if !x.is_transmute { return check_cast(ctx, n, a, t) }
		a = convert(ctx, a, default_type(a.type))
		if needs_drop(a.type) || needs_drop(t) || has_borrow(t) {
			err(ctx, n, "E0308", "`transmute` cannot create or consume owned values or borrows", "")
			return bad(ctx, n)
		}
		have, _ := layout(a.type)
		want, _ := layout(t)
		if have != want {
			err(ctx, n, "E0512", fmt.aprintf("cannot transmute between types of different sizes: `%s` has %d bytes, `%s` has %d", a.type.name, have, t.name, want), "sizes differ")
			return bad(ctx, n)
		}
		return new_clone(Expr{kind = .Transmute, type = t, span = span, a = a})
	case tree.Ternary_If_Expr:
		cond := check_condition(ctx, x.cond)
		a := check_expr(ctx, x.x, hint)
		b := check_expr(ctx, x.y, hint if hint != nil else a.type)
		t := unify_operands(ctx, n, &a, &b)
		if t.kind == .Invalid || cond.kind == .Invalid { return bad(ctx, n) }
		if is_untyped(t) {
			t = hint if hint != nil else default_type(t)
			a, b = convert(ctx, a, t), convert(ctx, b, t)
		}
		return new_clone(Expr{kind = .Ternary, type = t, span = span, a = a, b = cond, c = b})
	case tree.Ternary_When_Expr:
		cond := check_expr(ctx, x.cond, t_bool)
		if cond.kind != .Const_Bool {
			if cond.kind != .Invalid { err(ctx, x.cond, "E0308", "`when` needs a constant condition", "not a constant boolean") }
			return bad(ctx, n)
		}
		return check_expr(ctx, x.x if cond.flag else x.y, hint)
	case tree.Or_Else_Expr:
		a := check_pair(ctx, x.x)
		if a.kind == .Lookup && needs_drop(a.type.fields[0].type) { return owned_in_map(ctx, x.x, a.type.fields[0].type) }
		if a.kind == .Invalid { return a }
		t := a.type.fields[0].type
		b := convert(ctx, check_expr(ctx, x.y, t), t)
		if b.kind == .Invalid { return b }
		return new_clone(Expr{kind = .Or_Else, type = t, span = span, a = a, b = b})
	case tree.Type_Assertion: return check_assertion(ctx, n, x, false)
	case tree.Proc_Lit:
		if is_generic(ctx, signature(ctx, x)) { unsupported(ctx, n, "generic procedure literals"); return bad(ctx, n) }
		cname := local_cname(ctx, fmt.aprintf("lit%d_%s", span.start, ctx.file.name))
		inst, known := ctx.c.instances[cname] // an argument can be looked at twice: to infer `$T`, then to check it
		if !known {
			home := new_clone(ctx^)
			home.defaulting = nil // its body runs later, so what it calls there is no part of a default value
			e := new_clone(Entity{kind = .Proc, name = "literal", cname = cname, pkg = ctx.info.pkg, ctx = home, lit = x, span = span})
			resolve(ctx.c, e)
			inst = e.inst
			ctx.c.instances[cname] = inst
			use_inst(ctx, inst)
			check_defaults(e)
		}
		return new_clone(Expr{kind = .Proc, type = inst.type, span = span, inst = inst})
	case tree.Undef:
		err(ctx, n, "E0381", "uninitialized values are not allowed", "`---` leaves memory uninitialized")
		return bad(ctx, n)
	case tree.Unsupported: unsupported(ctx, n, x.what)
	case tree.Bad_Expr: err(ctx, n, "E0001", "expected an expression", "incomplete") // the parser let it through
	case:
		if is_type(ctx, n) { err(ctx, n, "E0423", "expected a value, found a type", "a type cannot be used as a value") } else { unsupported(ctx, n, "this expression") }
	}
	return bad(ctx, n)
}

@(private)
check_condition :: proc(ctx: ^Ctx, n: Node_Id) -> ^Expr {
	return convert(ctx, check_expr(ctx, n, t_bool), t_bool)
}

@(private)
local_cname :: proc(ctx: ^Ctx, name: string) -> string {
	owner := ctx.owner if ctx.owner != "" else ctx.inst.cname if ctx.inst != nil else ctx.info.cname
	return fmt.aprintf("%s__%s", owner, component(name))
}

@(private)
use_inst :: proc(ctx: ^Ctx, inst: ^Proc_Inst) {
	if ctx.inst != nil { append(&ctx.inst.deps, inst) } else { require_inst(ctx.info, inst) }
}

@(private)
check_ident :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Ident) -> ^Expr {
	if t, ok := ctx.env[x.name]; ok {
		err(ctx, n, "E0423", fmt.aprintf("expected a value, found type `%s`", t.name), "a type cannot be used as a value")
		return bad(ctx, n)
	}
	before := error_count(ctx.c.sink^)
	e := entity_of(ctx, n)
	if e == nil {
		if error_count(ctx.c.sink^) == before { undeclared(ctx, n, x.name) }
		return bad(ctx, n)
	}
	return entity_value(ctx, n, e)
}

@(private)
entity_value :: proc(ctx: ^Ctx, n: Node_Id, e: ^Entity) -> ^Expr {
	span := span_of(ctx, n)
	resolve(ctx.c, e)
	switch e.kind {
	case .Local: return new_clone(Expr{kind = .Local, type = e.local.type, span = span, local = e.local})
	case .Const:
		v := new_clone(e.value^)
		v.span = span
		return v
	case .Global:
		if !e.read_only && ctx.unsafe == 0 {
			d := label(err(ctx, n, "E0277", fmt.aprintf("unsynchronized access to mutable global `%s`", e.name), "any thread could be writing to it"), ctx.c.sink, e.span, "declared here")
			help(d, ctx.c.sink, "pass the state as an `inout` parameter, mark the global `@(rodata)`, or use an `unsafe` block")
			return bad(ctx, n)
		}
		return new_clone(Expr{kind = .Global, type = e.type, span = span, global = e})
	case .Proc:
		if e.generic {
			err(ctx, n, "E0282", fmt.aprintf("generic procedure `%s` can only be called", e.name), "its type parameters are unknown here")
			return bad(ctx, n)
		}
		// Once it is a value, nothing tells it from a safe procedure any more.
		if e.is_foreign && !need_unsafe(ctx, n, fmt.aprintf("taking foreign procedure `%s` as a value", e.name), "C code is outside the compiler's guarantees") { return bad(ctx, n) }
		return new_clone(Expr{kind = .Proc, type = e.type, span = span, inst = e.inst})
	case .Type:    err(ctx, n, "E0423", fmt.aprintf("expected a value, found type `%s`", e.name), "a type cannot be used as a value")
	case .Builtin: err(ctx, n, "E0423", fmt.aprintf("`%s` can only be called", e.name), "built into the compiler")
	case .Import, .Bottom: err(ctx, n, "E0423", fmt.aprintf("package `%s` cannot be used as a value", e.name), "expected a value")
	}
	return bad(ctx, n)
}

@(private)
enum_member :: proc(ctx: ^Ctx, t: ^Type, field: Node_Id) -> ^Expr {
	name := name_of(ctx, field)
	for m in t.members {
		if m.name == name { return new_clone(Expr{kind = .Const_Int, type = t, span = span_of(ctx, field), int_val = m.value}) }
	}
	err(ctx, field, "E0599", fmt.aprintf("enum `%s` has no member `%s`", t.name, name), "unknown member")
	return bad(ctx, field)
}

@(private)
check_selector :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Selector_Expr) -> ^Expr {
	if name := name_of(ctx, x.expr); name != "" {
		if base := lookup(ctx, name, x.expr); base != nil && (base.kind == .Import || base.kind == .Bottom) {
			e := entity_of(ctx, n)
			return entity_value(ctx, n, e) if e != nil else bad(ctx, n)
		}
	}
	if is_type(ctx, x.expr) {
		t := resolve_type(ctx, x.expr)
		if t.kind == .Enum { return enum_member(ctx, t, x.field) }
		if t.kind != .Invalid { err(ctx, n, "E0423", fmt.aprintf("type `%s` has no members", t.name), "not an enum") }
		return bad(ctx, n)
	}
	a := check_expr(ctx, x.expr)
	if a.kind == .Invalid { return a }
	field := name_of(ctx, x.field)
	base := a
	if a.type.kind == .Pointer {
		if !need_unsafe(ctx, n, "field access through a raw pointer", "the borrow checker cannot prove this pointer valid") { return bad(ctx, n) }
		base = new_clone(Expr{kind = .Deref, type = a.type.elem, span = a.span, a = a})
	}
	if base.type.kind == .Struct {
		for f, i in base.type.fields {
			if f.name != field { continue }
			// Safe code may hold and pass on what C filled in, but not look at the pointers inside.
			if base.type.entity.ctx.foreign_sig && has_raw(f.type) &&
			   !need_unsafe(ctx, n, fmt.aprintf("access to raw pointer field `%s`", f.name), "raw pointers are not tracked by the borrow checker") { return bad(ctx, n) }
			return new_clone(Expr{kind = .Field, type = f.type, span = span_of(ctx, n), a = base, index = i})
		}
	}
	err(ctx, x.field, "E0609", fmt.aprintf("type `%s` has no field `%s`", base.type.name, field), "unknown field")
	return bad(ctx, n)
}

// Places.

is_place :: proc(e: ^Expr) -> bool {
	#partial switch e.kind {
	case .Local, .Global, .Deref: return true
	case .Field: return is_place(e.a)
	case .Index: return e.a.type.kind == .Slice || e.a.type.kind == .Multi_Pointer || is_place(e.a)
	}
	return false
}

// An `inout` slice parameter is the one slice that grants write access to its elements: its caller
// proved the borrow exclusive. Slices held in any other place are shared.
@(private)
is_exclusive_slice :: proc(e: ^Expr) -> bool {
	return e.kind == .Local && e.type.kind == .Slice && e.local.mode == .Inout && e.local.ref == .Mut
}

@(private)
place_mutable :: proc(e: ^Expr) -> (ok: bool, why: string) {
	#partial switch e.kind {
	case .Local:
		switch e.local.ref {
		case .Mut: return true, ""
		case .Shared: return false, e.local.why_not
		case .None: return e.local.mutable, e.local.why_not
		}
	case .Global: return !e.global.read_only, "it is `@(rodata)`"
	case .Deref: return true, ""
	case .Field: return place_mutable(e.a)
	case .Index:
		#partial switch e.a.type.kind {
		case .Multi_Pointer: return true, ""
		case .String: return false, "strings are immutable"
		case .Dynamic: if e.a.type.text { return false, "the bytes of a `String` are immutable" }
		case .Slice:
			if is_exclusive_slice(e.a) { return true, "" }
			return false, "a slice is a shared borrow of its elements"
		}
		return place_mutable(e.a)
	}
	return false, "it is a temporary value"
}

@(private)
describe :: proc(e: ^Expr) -> string {
	#partial switch e.kind {
	case .Local:  return e.local.name
	case .Global: return e.global.name
	case .Field:  return fmt.aprintf("%s.%s", describe(e.a), e.a.type.fields[e.index].name)
	case .Index:  return fmt.aprintf("%s[..]", describe(e.a))
	case .Deref:  return fmt.aprintf("%s^", describe(e.a))
	}
	return "value"
}

@(private)
root_local :: proc(e: ^Expr) -> ^Local {
	e := e
	for {
		#partial switch e.kind {
		case .Local: return e.local
		case .Field, .Index: e = e.a
		case: return nil
		}
	}
}

@(private)
require_mutable :: proc(ctx: ^Ctx, n: Node_Id, e: ^Expr, code, action: string) -> bool {
	if e.kind == .Invalid { return false }
	if !is_place(e) {
		err(ctx, n, code, fmt.aprintf("cannot %s a temporary value", action), "not a variable")
		return false
	}
	ok, why := place_mutable(e)
	if ok { return true }
	d := err(ctx, n, code, fmt.aprintf("cannot %s `%s`: %s", action, describe(e), why), "not mutable")
	if l := root_local(e); l != nil {
		label(d, ctx.c.sink, l.span, "declared here")
		if l.mode == .None || l.mode == .In {
			if strings.has_prefix(why, "a slice") { help(d, ctx.c.sink, "take the slice as an `inout` parameter to write through it") } else if l.why_not != "" { help(d, ctx.c.sink, "declare the parameter `inout`, or work on a copy") }
		}
	}
	return false
}

// Conversions.

default_type :: proc(t: ^Type) -> ^Type {
	#partial switch t.kind {
	case .Untyped_Int:   return t_int
	case .Untyped_Float: return t_f64
	case .Untyped_Rune:  return t_rune
	}
	return t
}

@(private)
mismatch :: proc(ctx: ^Ctx, e: ^Expr, want: ^Type) -> ^Expr {
	d := error(ctx.c.sink, "E0308", e.span, fmt.aprintf("mismatched types: expected `%s`, found `%s`", want.name, e.type.name), fmt.aprintf("expected `%s`", want.name))
	if want == t_owned && e.type.kind == .String { help(d, ctx.c.sink, "make an owned copy with `clone(...)`") }
	if want.kind == .Slice && (e.type.kind == .Dynamic || e.type.kind == .Array) && e.type.elem == want.elem { help(d, ctx.c.sink, "take a slice of it with `[:]`") }
	if is_numeric(want) && is_numeric(e.type) { help(d, ctx.c.sink, fmt.aprintf("convert it explicitly with `%s(...)`", want.name)) }
	return new_clone(Expr{kind = .Invalid, type = t_invalid, span = e.span})
}

// The text of an owned `String`, borrowed from it.
@(private)
view :: proc(e: ^Expr) -> ^Expr {
	return new_clone(Expr{kind = .Slice, type = t_string, span = e.span, a = e}) if e.type == t_owned else e
}

// A string constant, or a choice between them. Where a `String` is expected, it stands for a new one.
@(private)
is_literal_text :: proc(e: ^Expr) -> bool {
	return e.kind == .Const_String || e.kind == .Ternary && is_literal_text(e.a) && is_literal_text(e.c)
}

// A new `String` with the text `e`.
@(private)
owned_copy :: proc(e: ^Expr, span: Span) -> ^Expr {
	args := make([]Arg, 1)
	args[0] = {expr = e, span = e.span}
	return new_clone(Expr{kind = .Builtin, builtin = .To_String, type = t_owned, span = span, args = args})
}

// Implicit conversion of `e` to `t`; anything else is a type error.
convert :: proc(ctx: ^Ctx, e: ^Expr, t: ^Type) -> ^Expr {
	if e.kind == .Invalid || t.kind == .Invalid { return new_clone(Expr{kind = .Invalid, type = t_invalid, span = e.span}) }
	if e.type == t {
		if is_untyped(t) {
			error(ctx.c.sink, "E0282", e.span, fmt.aprintf("cannot infer a type for `%s`", t.name), "give the variable a type")
			return new_clone(Expr{kind = .Invalid, type = t_invalid, span = e.span})
		}
		return e
	}
	if e.type == t_owned && t.kind == .String { return view(e) }
	if t == t_owned && is_literal_text(e) {
		if e.kind == .Const_String { return owned_copy(e, e.span) }
		return new_clone(Expr{kind = .Ternary, type = t, span = e.span, a = convert(ctx, e.a, t), b = e.b, c = convert(ctx, e.c, t)})
	}
	#partial switch e.type.kind {
	case .Untyped_Zero: return new_clone(Expr{kind = .Zero, type = t, span = e.span})
	case .Untyped_Nil:
		nilable := is_raw(t) || t.kind == .Dynamic || t.kind == .Map || t.kind == .Slice || t.kind == .Proc || (t.kind == .Union && !t.no_nil)
		if nilable { return new_clone(Expr{kind = .Zero, type = t, span = e.span}) }
		return mismatch(ctx, e, t)
	case .Untyped_Int, .Untyped_Rune, .Untyped_Float:
		if t.kind == .Union { break }
		if e.kind != .Const_Int && e.kind != .Const_Float { return mismatch(ctx, e, t) }
		out := new_clone(e^)
		out.type = t
		#partial switch t.kind {
		case .Int, .Rune:
			if e.kind == .Const_Float {
				if e.flt_val != math.trunc(e.flt_val) || abs(e.flt_val) > 1e30 { return mismatch(ctx, e, t) }
				out.kind, out.int_val = .Const_Int, i128(e.flt_val)
			}
			if !fits(out.int_val, t) {
				error(ctx.c.sink, "E0308", e.span, fmt.aprintf("constant %d does not fit in `%s`", out.int_val, t.name), "out of range")
				return new_clone(Expr{kind = .Invalid, type = t_invalid, span = e.span})
			}
			return out
		case .Float:
			ok: bool
			if out.flt_val, ok = float_constant(e, t); !ok {
				error(ctx.c.sink, "E0308", e.span, fmt.aprintf("constant does not fit in `%s`", t.name), "out of range")
				return new_clone(Expr{kind = .Invalid, type = t_invalid, span = e.span})
			}
			out.kind = .Const_Float
			return out
		}
		return mismatch(ctx, e, t)
	}
	if t.kind == .Union {
		from := default_type(e.type)
		best := -1
		for v, i in t.variants { if v == from { best = i } }
		if best < 0 && is_untyped(e.type) {
			for v, i in t.variants { if best < 0 && (v.kind == .Int && e.kind == .Const_Int && fits(e.int_val, v) || v.kind == .Float) { best = i } }
		}
		if best >= 0 { return new_clone(Expr{kind = .Wrap, type = t, span = e.span, a = convert(ctx, e, t.variants[best]), index = best}) }
	}
	if e.kind == .Const_String && t.kind == .Cstring {
		out := new_clone(e^)
		out.type = t
		return out
	}
	if t.kind == .Rawptr && (e.type.kind == .Pointer || e.type.kind == .Multi_Pointer) {
		return new_clone(Expr{kind = .Cast, type = t, span = e.span, a = e})
	}
	return mismatch(ctx, e, t)
}

@(private)
check_cast :: proc(ctx: ^Ctx, n: Node_Id, a: ^Expr, t: ^Type) -> ^Expr {
	if a.kind == .Invalid || t.kind == .Invalid { return bad(ctx, n) }
	if a.type == t { return a }
	if a.kind == .Const_Int && (t.kind == .Int || t.kind == .Rune) && is_untyped(a.type) || is_untyped(a.type) && t.kind == .Float { return convert(ctx, a, t) }
	from := default_type(a.type)
	if t.kind == .String && from == t_owned { return view(a) }
	if t.kind == .String && from == slice_of(t_u8) { return new_clone(Expr{kind = .Cast, type = t, span = span_of(ctx, n), a = a}) }
	bytes := dynamic_of(t_u8)
	if t == t_owned && from == bytes || t == bytes && from == t_owned { return new_clone(Expr{kind = .Transmute, type = t, span = span_of(ctx, n), a = a}) }
	if t == t_owned && (from.kind == .String || from == slice_of(t_u8)) || (t == t_owned || t.kind == .String) && from.kind == .Cstring && a.kind != .Const_String {
		// C may change or free what it handed out, so its text is copied.
		if from.kind == .Cstring && !need_unsafe(ctx, n, "reading a `cstring`", "reads memory until it finds a zero byte") { return bad(ctx, n) }
		return owned_copy(a, span_of(ctx, n))
	}
	if v := cast_constant(a, t); v != nil {
		v.span = span_of(ctx, n)
		return v
	}
	number := proc(t: ^Type) -> bool { return is_numeric(t) || t.kind == .Enum || t.kind == .Bool }
	ok := number(from) && is_numeric(t) || is_integer(from) && t.kind == .Enum
	if from.kind == .Bool && t.kind == .Float { ok = false }
	if is_raw(from) && is_raw(t) || is_raw(from) && t.name == "uintptr" || from.name == "uintptr" && is_raw(t) {
		if !need_unsafe(ctx, n, "a raw pointer cast", "the result's validity cannot be checked") { return bad(ctx, n) }
		ok = true
	}
	if !ok {
		if t.kind == .Union || is_untyped(a.type) { return convert(ctx, a, t) }
		d := err(ctx, n, "E0605", fmt.aprintf("cannot convert `%s` to `%s`", a.type.name, t.name), "invalid conversion")
		if t.kind == .String && from == bytes { help(d, ctx.c.sink, "take a slice of it with `[:]`") }
		return bad(ctx, n)
	}
	b := a if !is_untyped(a.type) else convert(ctx, a, from)
	if b.kind == .Invalid { return b }
	return new_clone(Expr{kind = .Cast, type = t, span = span_of(ctx, n), a = b})
}

// The value of a conversion between numbers, if it is known and representable.
@(private)
cast_constant :: proc(a: ^Expr, t: ^Type) -> ^Expr {
	if a.kind != .Const_Int && a.kind != .Const_Float || !is_numeric(t) && t.kind != .Enum { return nil }
	out := new_clone(a^)
	out.type = t
	if t.kind == .Float {
		v, ok := float_constant(a, t)
		out.kind, out.flt_val = .Const_Float, v
		return out if ok else nil
	}
	if a.kind == .Const_Float {
		if math.is_nan(a.flt_val) || abs(a.flt_val) > 1e30 || t.kind == .Enum { return nil }
		out.kind, out.int_val = .Const_Int, i128(math.trunc(a.flt_val))
	}
	return out if fits(out.int_val, t) else nil
}

// The value a constant has once it is a `t`: rounded once, straight from what is written.
@(private)
float_constant :: proc(e: ^Expr, t: ^Type) -> (v: f64, ok: bool) {
	if e.kind == .Const_Float {
		v = f64(f32(e.flt_val)) if t.bits == 32 else e.flt_val
		return v, !math.is_inf(v) || math.is_inf(e.flt_val)
	}
	if t.bits != 32 { return f64(e.int_val), true }
	if e.int_val >= 0 && e.int_val <= i128(max(u64)) { return f64(f32(u64(e.int_val))), true }
	if e.int_val < 0 && e.int_val >= i128(min(i64)) { return f64(f32(i64(e.int_val))), true }
	return f64(f32(e.int_val)), true
}

// Operators.

@(private)
unify_operands :: proc(ctx: ^Ctx, n: Node_Id, a, b: ^^Expr) -> ^Type {
	x, y := a^, b^
	if x.kind == .Invalid || y.kind == .Invalid { return t_invalid }
	if x.type == y.type { return x.type }
	if x.type == t_owned && y.type.kind == .String { a^ = view(x); return t_string }
	if y.type == t_owned && x.type.kind == .String { b^ = view(y); return t_string }
	ux, uy := is_untyped(x.type), is_untyped(y.type)
	if ux && uy && is_numeric(x.type) && is_numeric(y.type) {
		rank :: proc(t: ^Type) -> int { return 2 if t.kind == .Untyped_Float else 1 if t.kind == .Untyped_Rune else 0 }
		t := x.type if rank(x.type) >= rank(y.type) else y.type
		promote :: proc(e: ^Expr, t: ^Type) -> ^Expr {
			o := new_clone(e^)
			o.type = t
			if t.kind == .Untyped_Float && e.kind == .Const_Int { o.kind, o.flt_val = .Const_Float, f64(e.int_val) }
			return o
		}
		a^, b^ = promote(x, t), promote(y, t)
		return t
	}
	if ux && !uy {
		a^ = convert(ctx, x, y.type)
		return a^.type
	}
	if uy && !ux || y.kind == .Const_String && x.type.kind == .Cstring {
		b^ = convert(ctx, y, x.type)
		return b^.type
	}
	raw :: proc(t: ^Type) -> bool { return t.kind == .Pointer || t.kind == .Multi_Pointer }
	if x.type.kind == .Rawptr && raw(y.type) || y.type.kind == .Rawptr && raw(x.type) {
		a^, b^ = convert(ctx, x, t_rawptr), convert(ctx, y, t_rawptr)
		return t_rawptr
	}
	d := err(ctx, n, "E0308", fmt.aprintf("mismatched operands: `%s` and `%s`", x.type.name, y.type.name), "both sides must have the same type")
	if is_numeric(x.type) && is_numeric(y.type) { help(d, ctx.c.sink, fmt.aprintf("convert one side explicitly, e.g. `%s(...)`", x.type.name)) }
	return t_invalid
}

@(private)
check_unary :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Unary_Expr, hint: ^Type) -> ^Expr {
	span := span_of(ctx, n)
	if x.op == .And {
		a := check_expr(ctx, x.expr)
		if a.kind == .Invalid { return a }
		if ctx.unsafe == 0 {
			help(err(ctx, n, "E0133", "taking a raw address requires an `unsafe` block", "creates an untracked pointer"), ctx.c.sink, fmt.aprintf("pass `in %s` or `inout %s` to lend it to a procedure", describe(a), describe(a)))
			return bad(ctx, n)
		}
		if !is_place(a) {
			err(ctx, n, "E0308", "cannot take the address of a temporary value", "not a variable")
			return bad(ctx, n)
		}
		return new_clone(Expr{kind = .Address, type = pointer_to(a.type), span = span, a = a})
	}
	if x.expr == 0 { // the parser lets a lone operator through
		err(ctx, n, "E0001", fmt.aprintf("expected an operand after `%s`", tree.op_text(x.op)), "")
		return bad(ctx, n)
	}
	a := check_expr(ctx, x.expr, hint)
	if a.kind == .Invalid { return a }
	ok := false
	#partial switch x.op {
	case .Add, .Sub: ok = is_numeric(a.type) && a.type.kind != .Rune
	case .Xor: ok = is_integer(a.type)
	case .Not: ok = a.type.kind == .Bool
	}
	if !ok {
		err(ctx, n, "E0600", fmt.aprintf("operator `%s` cannot be applied to `%s`", tree.op_text(x.op), a.type.name), "invalid operand")
		return bad(ctx, n)
	}
	if x.op == .Add { return a }
	out := new_clone(a^)
	out.span = span
	#partial switch a.kind {
	case .Const_Bool:  out.flag = !a.flag; return out
	case .Const_Float: out.flt_val = -a.flt_val; return out
	case .Const_Int:
		out.int_val = -a.int_val if x.op == .Sub else ~a.int_val
		if is_untyped(a.type) || fits(out.int_val, a.type) { return out }
	}
	return new_clone(Expr{kind = .Unary, type = a.type, span = span, a = a, op = x.op})
}

@(private)
check_binary :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Binary_Expr, hint: ^Type) -> ^Expr {
	op := x.op
	#partial switch op {
	case .Range_Half, .Range_Full:
		err(ctx, n, "E0308", "a range is only allowed in `for` and `case`", "not a value")
		return bad(ctx, n)
	case .In, .Not_In: return check_contains(ctx, n, x)
	}
	compares := op == .Cmp_Eq || op == .Not_Eq || op == .Lt || op == .Gt || op == .Lt_Eq || op == .Gt_Eq
	inner := nil if compares else hint
	a, b: ^Expr
	if shift, ok := data(ctx, unparen(ctx, x.left)).(tree.Binary_Expr); ok && (shift.op == .Shl || shift.op == .Shr) && op != .Shl && op != .Shr {
		// `1 << n & mask`: a constant that is shifted takes its type from the other operand.
		b = check_expr(ctx, x.right, inner)
		a = check_expr(ctx, x.left, b.type if b.kind != .Invalid && !is_untyped(b.type) else inner)
		return binary(ctx, n, op, a, b, inner)
	}
	a = check_expr(ctx, x.left, inner)
	if _, implicit := data(ctx, x.left).(tree.Implicit_Selector_Expr); implicit && a.kind == .Invalid { return a }
	b = check_expr(ctx, x.right, a.type if a.kind != .Invalid && !is_untyped(a.type) else inner)
	return binary(ctx, n, op, a, b, inner)
}

// `k in m` and `k not_in m`.
@(private)
check_contains :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Binary_Expr) -> ^Expr {
	m := check_expr(ctx, x.right)
	if m.kind == .Invalid { return m }
	if m.type.kind != .Map {
		err(ctx, x.right, "E0308", fmt.aprintf("`%s` looks a key up in a map, found `%s`", tree.op_text(x.op), m.type.name), "not a map")
		return bad(ctx, n)
	}
	k := lookup_key(ctx, x.left, m.type)
	if k.kind == .Invalid { return k }
	args := make([]Arg, 2)
	args[0], args[1] = {expr = m, span = m.span}, {expr = k, span = k.span}
	found := new_clone(Expr{kind = .Builtin, builtin = .Contains, type = t_bool, span = span_of(ctx, n), args = args})
	return found if x.op == .In else new_clone(Expr{kind = .Unary, type = t_bool, span = found.span, a = found, op = .Not})
}

// A key to look up is only read, so text serves for a `String`.
@(private)
lookup_key :: proc(ctx: ^Ctx, n: Node_Id, m: ^Type) -> ^Expr {
	t := t_string if m.key == t_owned else m.key
	return convert(ctx, check_expr(ctx, n, t), t)
}

@(private)
owned_in_map :: proc(ctx: ^Ctx, n: Node_Id, t: ^Type) -> ^Expr {
	help(err(ctx, n, "E0507", fmt.aprintf("cannot move `%s` out of a map", t.name), "the map would lose its value"), ctx.c.sink, "test with `in` and borrow the value as `m[k]`, or take it out with `delete_key`")
	return bad(ctx, n)
}

@(private)
binary :: proc(ctx: ^Ctx, n: Node_Id, op: Op, a, b: ^Expr, hint: ^Type = nil) -> ^Expr {
	a, b := a, b
	if a.kind == .Invalid || b.kind == .Invalid { return bad(ctx, n) }
	span := span_of(ctx, n)
	reject :: proc(ctx: ^Ctx, n: Node_Id, op: Op, t: ^Type) -> ^Expr {
		err(ctx, n, "E0369", fmt.aprintf("operator `%s` cannot be applied to `%s`", tree.op_text(op), t.name), "invalid operands")
		return bad(ctx, n)
	}
	if op == .Shl || op == .Shr {
		if !is_integer(a.type) { return reject(ctx, n, op, a.type) }
		if !is_integer(b.type) { return reject(ctx, n, op, b.type) }
		if b.kind == .Const_Int && b.int_val < 0 {
			err(ctx, n, "E0308", "negative shift count", "always panics")
			return bad(ctx, n)
		}
		if a.kind == .Const_Int && b.kind == .Const_Int && is_untyped(a.type) {
			out := new_clone(a^)
			out.span = span
			if op == .Shr { out.int_val = a.int_val >> uint(min(b.int_val, 126)) } else {
				if b.int_val > 63 && a.int_val != 0 || abs(a.int_val) > 1<<63 {
					err(ctx, n, "E0308", "constant shift overflows", "result is too large")
					return bad(ctx, n)
				}
				out.int_val = a.int_val << uint(min(b.int_val, 63))
				if abs(out.int_val) > 1<<64 {
					err(ctx, n, "E0308", "constant shift overflows", "result is too large")
					return bad(ctx, n)
				}
			}
			return out
		}
		// An untyped operand takes the type of its context; what is shifted out is lost either way.
		if is_untyped(a.type) { a = convert(ctx, a, hint if hint != nil && hint.kind == .Int else t_int) }
		if is_untyped(b.type) { b = convert(ctx, b, t_int) }
		if a.kind == .Const_Int && b.kind == .Const_Int && b.int_val < 64 && abs(a.int_val) <= 1<<62 {
			v := a.int_val << uint(b.int_val) if op == .Shl else a.int_val >> uint(b.int_val)
			if fits(v, a.type) { return new_clone(Expr{kind = .Const_Int, type = a.type, span = span, int_val = v}) }
		}
		return new_clone(Expr{kind = .Binary, type = a.type, span = span, a = a, b = b, op = op})
	}
	a, b = view(a), view(b) // text is compared as text, whoever owns it
	t := unify_operands(ctx, n, &a, &b)
	if t.kind == .Invalid { return bad(ctx, n) }

	ok := false
	result := t
	#partial switch op {
	case .Cmp_And, .Cmp_Or: ok = t.kind == .Bool
	case .Cmp_Eq, .Not_Eq:
		result = t_bool
		#partial switch t.kind {
		case .Bool, .Int, .Float, .Rune, .String, .Enum, .Untyped_Int, .Untyped_Float, .Untyped_Rune: ok = true
		case .Pointer, .Multi_Pointer, .Rawptr, .Cstring, .Proc: ok = true
		case .Union, .Dynamic, .Map, .Slice: ok = (a.kind == .Zero || b.kind == .Zero) && !t.no_nil // `== nil`
		}
	case .Lt, .Gt, .Lt_Eq, .Gt_Eq:
		result = t_bool
		ok = is_numeric(t) || t.kind == .String || t.kind == .Enum
	case .Add, .Sub, .Mul, .Quo: ok = is_numeric(t)
	case .Mod, .Mod_Mod, .And, .Or, .Xor, .And_Not: ok = is_integer(t)
	}
	if !ok { return reject(ctx, n, op, t) }
	if a.kind == .Const_Int && b.kind == .Const_Int || a.kind == .Const_Float && b.kind == .Const_Float || a.kind == .Const_Bool && b.kind == .Const_Bool || a.kind == .Const_String && b.kind == .Const_String {
		if v := fold(ctx, n, op, a^, b^, t); v != nil {
			v.span = span
			return v
		}
	}
	if is_untyped(t) {
		a, b = convert(ctx, a, default_type(t)), convert(ctx, b, default_type(t))
		if result == t { result = default_type(t) }
	}
	return new_clone(Expr{kind = .Binary, type = result, span = span, a = a, b = b, op = op})
}

// Folds constants. Returns nil to leave typed overflow and division by zero to the run-time semantics.
@(private)
fold :: proc(ctx: ^Ctx, n: Node_Id, op: Op, a, b: Expr, t: ^Type) -> ^Expr {
	boolean :: proc(v: bool) -> ^Expr { return new_clone(Expr{kind = .Const_Bool, type = t_bool, flag = v}) }
	compare :: proc(op: Op, a, b: $T) -> ^Expr {
		#partial switch op {
		case .Cmp_Eq: return boolean(a == b)
		case .Not_Eq: return boolean(a != b)
		case .Lt:     return boolean(a < b)
		case .Gt:     return boolean(a > b)
		case .Lt_Eq:  return boolean(a <= b)
		case .Gt_Eq:  return boolean(a >= b)
		}
		return nil
	}
	#partial switch a.kind {
	case .Const_String: return compare(op, a.str_val, b.str_val)
	case .Const_Bool:
		#partial switch op {
		case .Cmp_And: return boolean(a.flag && b.flag)
		case .Cmp_Or:  return boolean(a.flag || b.flag)
		case .Cmp_Eq:  return boolean(a.flag == b.flag)
		case .Not_Eq:  return boolean(a.flag != b.flag)
		}
	case .Const_Float:
		if v := compare(op, a.flt_val, b.flt_val); v != nil { return v }
		x := a.flt_val
		#partial switch op {
		case .Add: x += b.flt_val
		case .Sub: x -= b.flt_val
		case .Mul: x *= b.flt_val
		case .Quo: x /= b.flt_val
		}
		if t.bits == 32 { x = f64(f32(x)) }
		return new_clone(Expr{kind = .Const_Float, type = t, flt_val = x}) if !math.is_nan(x) && !math.is_inf(x) else nil
	case .Const_Int:
		if v := compare(op, a.int_val, b.int_val); v != nil { return v }
		x, y := a.int_val, b.int_val
		LIMIT :: i128(1) << 63
		#partial switch op {
		case .Quo, .Mod, .Mod_Mod:
			if y == 0 {
				if is_untyped(t) {
					err(ctx, n, "E0308", "constant division by zero", "always panics")
					return bad(ctx, n)
				}
				return nil
			}
			if y == -1 && !is_untyped(t) && !fits(-x, t) { return nil } // left to panic
		case .Mul:
			if abs(x) > LIMIT || abs(y) > LIMIT { return nil }
		}
		#partial switch op {
		case .Add: x += y
		case .Sub: x -= y
		case .Mul: x *= y
		case .Quo: x /= y
		case .Mod: x %= y
		case .Mod_Mod: x %%= y
		case .And: x &= y
		case .Or:  x |= y
		case .Xor: x ~= y
		case .And_Not: x &~= y
		}
		if !is_untyped(t) && !fits(x, t) { return nil }
		if is_untyped(t) && abs(x) > LIMIT*2 {
			err(ctx, n, "E0308", "constant expression overflows", "too large for any integer type")
			return bad(ctx, n)
		}
		return new_clone(Expr{kind = .Const_Int, type = t, int_val = x})
	}
	return nil
}

@(private)
check_index_value :: proc(ctx: ^Ctx, n: Node_Id) -> ^Expr {
	i := check_expr(ctx, n, t_int)
	if i.kind == .Invalid { return i }
	if is_untyped(i.type) { return convert(ctx, i, t_int) }
	if i.type.kind != .Int { return mismatch(ctx, i, t_int) }
	return i
}

@(private)
check_index :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Index_Expr) -> ^Expr {
	a := check_expr(ctx, x.expr)
	if a.type.kind == .Map {
		k := lookup_key(ctx, x.index, a.type)
		return new_clone(Expr{kind = .Index, type = a.type.elem, span = span_of(ctx, n), a = a, b = k}) if k.kind != .Invalid else k
	}
	if a.kind == .Invalid {
		check_expr(ctx, x.index)
		return bad(ctx, n)
	}
	i := check_index_value(ctx, x.index)
	if i.kind == .Invalid { return bad(ctx, n) }
	t: ^Type
	#partial switch a.type.kind {
	case .Array:
		t = a.type.elem
		if i.kind == .Const_Int && (i.int_val < 0 || i.int_val >= i128(a.type.count)) {
			error(ctx.c.sink, "E0308", i.span, fmt.aprintf("index %d is out of bounds for `%s`", i.int_val, a.type.name), "always panics")
			return bad(ctx, n)
		}
	case .Slice, .Dynamic: t = a.type.elem
	case .String: t = t_u8
	case .Multi_Pointer:
		if !need_unsafe(ctx, n, "indexing a multi-pointer", "its length is unknown, so this cannot be bounds-checked") { return bad(ctx, n) }
		t = a.type.elem
	case:
		err(ctx, n, "E0608", fmt.aprintf("cannot index into `%s`", a.type.name), "not indexable")
		return bad(ctx, n)
	}
	return new_clone(Expr{kind = .Index, type = t, span = span_of(ctx, n), a = a, b = i})
}

@(private)
check_slice :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Slice_Expr) -> ^Expr {
	a := check_expr(ctx, x.expr)
	lo := check_index_value(ctx, x.low) if x.low != 0 else nil
	hi := check_index_value(ctx, x.high) if x.high != 0 else nil
	if a.kind == .Invalid || lo != nil && lo.kind == .Invalid || hi != nil && hi.kind == .Invalid { return bad(ctx, n) }
	t: ^Type
	#partial switch a.type.kind {
	case .Array, .Dynamic: t = slice_of(a.type.elem) if !a.type.text else t_string
	case .Slice, .String:  t = a.type
	case .Multi_Pointer:
		if !need_unsafe(ctx, n, "slicing a multi-pointer", "its length is unknown") { return bad(ctx, n) }
		if hi == nil {
			err(ctx, n, "E0308", "slicing a multi-pointer needs an upper bound", "length unknown")
			return bad(ctx, n)
		}
		t = slice_of(a.type.elem)
	case:
		err(ctx, n, "E0608", fmt.aprintf("cannot slice `%s`", a.type.name), "not sliceable")
		return bad(ctx, n)
	}
	return new_clone(Expr{kind = .Slice, type = t, span = span_of(ctx, n), a = a, b = lo, c = hi})
}

@(private)
check_literal_value :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Comp_Lit, hint: ^Type) -> ^Expr {
	span := span_of(ctx, n)
	elems := nodes(ctx, x.elems)
	t := hint
	if x.type != 0 {
		if at, ok := data(ctx, x.type).(tree.Array_Type); ok && at.len != 0 {
			if u, is_unary := data(ctx, at.len).(tree.Unary_Expr); is_unary && u.op == .Question {
				elem := resolve_type(ctx, at.elem)
				t = array_of(elem, i64(len(elems))) if elem.kind != .Invalid else t_invalid
			} else { t = resolve_type(ctx, x.type) }
		} else { t = resolve_type(ctx, x.type) }
	}
	if t == nil {
		if len(elems) == 0 { return new_clone(Expr{kind = .Zero, type = t_untyped_zero, span = span}) }
		err(ctx, n, "E0282", "cannot infer the type of this literal", "write the type before `{`")
		return bad(ctx, n)
	}
	if t.kind == .Invalid { return bad(ctx, n) }
	if len(elems) == 0 { return new_clone(Expr{kind = .Zero, type = t, span = span}) }
	#partial switch t.kind {
	case .Struct:
		list := make([]^Expr, len(t.fields))
		_, named := data(ctx, elems[0]).(tree.Field_Value)
		ok := true
		for elem, i in elems {
			index, value := i, elem
			if fv, is_named := data(ctx, elem).(tree.Field_Value); is_named != named {
				err(ctx, elem, "E0308", "cannot mix named and positional fields", "")
				return bad(ctx, n)
			} else if is_named {
				index, value = -1, fv.value
				name := name_of(ctx, fv.field)
				for f, j in t.fields { if f.name == name { index = j } }
				if index < 0 {
					err(ctx, fv.field, "E0560", fmt.aprintf("struct `%s` has no such field", t.name), "unknown field")
					ok = false
					continue
				}
				if list[index] != nil { err(ctx, fv.field, "E0062", "field given twice", "duplicate") }
			}
			if index >= len(t.fields) {
				err(ctx, elem, "E0308", fmt.aprintf("too many values for struct `%s`", t.name), "")
				return bad(ctx, n)
			}
			list[index] = convert(ctx, check_expr(ctx, value, t.fields[index].type), t.fields[index].type)
			ok &&= list[index].kind != .Invalid
		}
		if !named && len(elems) != len(t.fields) {
			err(ctx, n, "E0308", fmt.aprintf("struct `%s` has %d fields, but %d values were given", t.name, len(t.fields), len(elems)), "name the fields to leave some out")
			ok = false
		}
		return new_clone(Expr{kind = .Aggregate, type = t, span = span, list = list}) if ok else bad(ctx, n)
	case .Map:
		keys, list := make([]^Expr, len(elems)), make([]^Expr, len(elems))
		ok := true
		for elem, i in elems {
			fv, keyed := data(ctx, elem).(tree.Field_Value)
			if !keyed { err(ctx, elem, "E0308", "an entry of a map is written as `key = value`", "no key"); return bad(ctx, n) }
			keys[i] = convert(ctx, check_expr(ctx, fv.field, t.key), t.key)
			list[i] = convert(ctx, check_expr(ctx, fv.value, t.elem), t.elem)
			ok &&= keys[i].kind != .Invalid && list[i].kind != .Invalid
		}
		return new_clone(Expr{kind = .Aggregate, type = t, span = span, keys = keys, list = list}) if ok else bad(ctx, n)
	case .Array, .Slice, .Dynamic:
		if t.text { break }
		if t.kind == .Array && i64(len(elems)) != t.count {
			err(ctx, n, "E0308", fmt.aprintf("`%s` needs %d elements, found %d", t.name, t.count, len(elems)), "wrong number of elements")
			return bad(ctx, n)
		}
		list := make([]^Expr, len(elems))
		ok := true
		for elem, i in elems {
			if _, keyed := data(ctx, elem).(tree.Field_Value); keyed { unsupported(ctx, elem, "indexed array elements"); return bad(ctx, n) }
			list[i] = convert(ctx, check_expr(ctx, elem, t.elem), t.elem)
			ok &&= list[i].kind != .Invalid
		}
		return new_clone(Expr{kind = .Aggregate, type = t, span = span, list = list}) if ok else bad(ctx, n)
	}
	err(ctx, n, "E0308", fmt.aprintf("`%s` cannot be written as a literal with elements", t.name), "")
	return bad(ctx, n)
}

// `x.(T)` and `x.?`. The two-value form is always safe; the one-value form of `.(T)` would read one
// variant while ignoring the others, so it is rejected, and `.?` carries a run-time nil check.
@(private)
check_assertion :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Type_Assertion, pair: bool) -> ^Expr {
	a := check_expr(ctx, x.expr)
	if a.kind == .Invalid { return a }
	if a.type.kind != .Union {
		err(ctx, n, "E0308", fmt.aprintf("type assertion on `%s`, which is not a union", a.type.name), "expected a union")
		return bad(ctx, n)
	}
	span := span_of(ctx, n)
	index := -1
	is_question := false
	if u, ok := data(ctx, x.type).(tree.Unary_Expr); ok && u.op == .Question {
		is_question = true
		if len(a.type.variants) == 1 { index = 0 } else {
			err(ctx, n, "E0308", fmt.aprintf("`.?` needs a union with exactly one variant; `%s` has %d", a.type.name, len(a.type.variants)), "")
			return bad(ctx, n)
		}
	} else {
		t := resolve_type(ctx, x.type)
		if t.kind == .Invalid { return bad(ctx, n) }
		for v, i in a.type.variants { if v == t { index = i } }
		if index < 0 {
			err(ctx, x.type, "E0308", fmt.aprintf("`%s` is not a variant of `%s`", t.name, a.type.name), "not a variant")
			return bad(ctx, n)
		}
	}
	t := a.type.variants[index]
	if needs_drop(t) {
		help(err(ctx, n, "E0507", fmt.aprintf("cannot move `%s` out of a union", t.name), "the union would lose its value"), ctx.c.sink, "borrow it with `switch v in ... { case T: ... }`")
		return bad(ctx, n)
	}
	if pair { return new_clone(Expr{kind = .Assert, type = tuple_of({t, t_bool}), span = span, a = a, index = index}) }
	if is_question { return new_clone(Expr{kind = .Unwrap, type = t, span = span, a = a, index = index}) }
	rest: [dynamic]string
	for v, i in a.type.variants { if i != index { append(&rest, fmt.aprintf("`%s`", v.name)) } }
	d := err(ctx, n, "E0004", fmt.aprintf("reading variant `%s` of `%s` without handling the others", t.name, a.type.name),
		fmt.aprintf("not covered: %s", strings.join(rest[:], ", ") if len(rest) > 0 else "nil"))
	if a.type.entity != nil { label(d, ctx.c.sink, a.type.entity.span, "union declared here") }
	help(d, ctx.c.sink, "use `switch v in x { ... }`, or `v, ok := x.(T)` and test `ok`")
	return bad(ctx, n)
}

// An expression used where a (value, bool) pair is wanted.
@(private)
check_pair :: proc(ctx: ^Ctx, n: Node_Id) -> ^Expr {
	inner := unparen(ctx, n)
	if ta, ok := data(ctx, inner).(tree.Type_Assertion); ok { return check_assertion(ctx, inner, ta, true) }
	e := check_expr(ctx, n)
	if e.kind == .Invalid { return e }
	if e.kind == .Index && e.a.type.kind == .Map {
		return new_clone(Expr{kind = .Lookup, type = tuple_of({e.type, t_bool}), span = e.span, a = e.a, b = e.b})
	}
	if e.type.kind != .Tuple || len(e.type.fields) != 2 || e.type.fields[1].type != t_bool {
		err(ctx, n, "E0308", fmt.aprintf("expected a value with an `ok` flag, found `%s`", e.type.name), "expected `(T, bool)`")
		return bad(ctx, n)
	}
	return e
}
