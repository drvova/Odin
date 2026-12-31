package mir

import "core:fmt"
import "sema"

@(private)
Scope_Item :: struct {
	local:    Local_Id,
	is_defer: bool,
	deferred: []sema.Stmt, // what a `defer` runs
	end:      Span,
}

@(private)
Scope :: struct {
	items: [dynamic]Scope_Item,
	end:   Span,
	brief: bool, // of a statement or a part of one, not of a block
}

@(private)
Target :: struct {
	break_to:    Block_Id,
	continue_to: Block_Id,
	depth:       int, // number of scopes that stay open after leaving
}

@(private)
Builder :: struct {
	body:    ^Body,
	at:      Block_Id,
	scopes:  [dynamic]Scope,
	targets: map[sema.Node_Id]Target,
	locals:  map[^sema.Local]Local_Id,
	held:    map[^Expr]Local_Id, // see `prepare`
	lending: Span, // the `inout` argument whose place is being found
}

@(private)
lower_proc :: proc(inst: ^Proc_Inst) -> ^Body {
	b := Builder{body = new(Body)}
	b.body.inst = inst
	b.body.name = inst.cname
	append(&b.body.locals, Local{name = "_ret", type = inst.type.result, span = inst.span})
	b.at = new_block(&b)
	push_scope(&b, inst.end)
	for p in inst.params {
		t := p.type if p.ref == .None else sema.ref_to(p.type, p.ref == .Mut)
		id := new_local(&b, Local{name = p.name, type = t, span = p.span, param = true, mode = p.mode})
		b.locals[p] = id
		append(&b.scopes[0].items, Scope_Item{local = id})
	}
	b.body.params = len(inst.params)
	for r in inst.results {
		id := declare(&b, r)
		assign(&b, place_of(id), zero(r.type, r.span), r.span)
		append(&b.scopes[0].items, Scope_Item{local = id})
	}
	lower_block(&b, inst.body, inst.end)
	pop_scope(&b)
	terminate(&b, {kind = .Return if inst.type.result.kind == .Void else .Missing_Return, span = inst.end})
	return b.body
}

@(private)
lower_globals :: proc(info: ^Package_Info) -> ^Body {
	b := Builder{body = new(Body)}
	any := false
	for e in info.order {
		if e.kind != .Global || e.pkg != info.pkg || e.value == nil || e.value.kind == .Zero { continue }
		if !any {
			any = true
			b.body.name = sema.component("package init")
			append(&b.body.locals, Local{name = "_ret", type = sema.t_void, span = e.span})
			b.at = new_block(&b)
			push_scope(&b, e.span)
		}
		lower_into(&b, Place{local = GLOBAL, global = e}, e.value)
	}
	if !any { return nil }
	pop_scope(&b)
	terminate(&b, {kind = .Return})
	return b.body
}

// Blocks, scopes and temporaries.

@(private)
new_block :: proc(b: ^Builder) -> Block_Id {
	append(&b.body.blocks, Basic_Block{})
	return Block_Id(len(b.body.blocks)-1)
}

@(private)
emit :: proc(b: ^Builder, s: Stmt) { append(&b.body.blocks[b.at].stmts, s) }

@(private)
terminate :: proc(b: ^Builder, t: Terminator) {
	if b.body.blocks[b.at].term.kind == .None { b.body.blocks[b.at].term = t }
}

@(private)
jump :: proc(b: ^Builder, to: Block_Id) {
	targets := make([]Block_Id, 1)
	targets[0] = to
	terminate(b, {kind = .Goto, targets = targets})
}

@(private)
branch :: proc(b: ^Builder, cond: Operand, yes, no: Block_Id) {
	targets := make([]Block_Id, 2)
	targets[0], targets[1] = yes, no
	terminate(b, {kind = .Branch, cond = cond, targets = targets, span = cond.span})
}

@(private)
new_local :: proc(b: ^Builder, l: Local) -> Local_Id {
	append(&b.body.locals, l)
	return Local_Id(len(b.body.locals)-1)
}

@(private)
declare :: proc(b: ^Builder, l: ^sema.Local) -> Local_Id {
	t := l.type if l.ref == .None else sema.ref_to(l.type, l.ref == .Mut)
	id := new_local(b, {name = l.name, type = t, span = l.span})
	b.locals[l] = id
	return id
}

// A temporary lives until the end of the statement being lowered.
@(private)
temp :: proc(b: ^Builder, t: ^Type, span: Span) -> Local_Id {
	id := new_local(b, {type = t, span = span})
	append(&b.scopes[len(b.scopes)-1].items, Scope_Item{local = id})
	return id
}

@(private)
push_scope :: proc(b: ^Builder, end: Span) { append(&b.scopes, Scope{end = end}) }

@(private)
push_brief :: proc(b: ^Builder, end: Span) { append(&b.scopes, Scope{end = end, brief = true}) }

@(private)
pop_scope :: proc(b: ^Builder) {
	leave(b, len(b.scopes)-1)
	pop(&b.scopes)
}

// Emits the cleanup of every scope from the innermost down to `depth`, without closing them.
@(private)
leave :: proc(b: ^Builder, depth: int, from := max(int)) {
	for i := min(len(b.scopes), from)-1; i >= depth; i -= 1 {
		end := b.scopes[i].end
		for j := len(b.scopes[i].items)-1; j >= 0; j -= 1 {
			item := b.scopes[i].items[j]
			if item.is_defer {
				lower_block(b, item.deferred, item.end)
				continue
			}
			if needs_drop(b.body.locals[item.local].type) { emit(b, {kind = .Drop, place = place_of(item.local), span = end}) }
			emit(b, {kind = .Dead, place = place_of(item.local), span = end})
		}
	}
}

@(private)
assign :: proc(b: ^Builder, p: Place, op: Operand, span: Span) {
	emit(b, {kind = .Assign, place = p, value = {kind = .Use, type = op.type, a = op}, span = span})
}

@(private)
assign_value :: proc(b: ^Builder, p: Place, v: Rvalue, span: Span) { emit(b, {kind = .Assign, place = p, value = v, span = span}) }

@(private)
zero :: proc(t: ^Type, span: Span) -> Operand {
	return {kind = .Const, type = t, span = span, value = new_clone(Expr{kind = .Zero, type = t, span = span})}
}

@(private)
const_int :: proc(v: i128, t: ^Type, span: Span) -> Operand {
	return {kind = .Const, type = t, span = span, value = new_clone(Expr{kind = .Const_Int, type = t, int_val = v, span = span})}
}

@(private)
const_bool :: proc(v: bool, span: Span) -> Operand {
	return {kind = .Const, type = sema.t_bool, span = span, value = new_clone(Expr{kind = .Const_Bool, type = sema.t_bool, flag = v, span = span})}
}

@(private)
copy_of :: proc(b: ^Builder, p: Place, span: Span) -> Operand { return {kind = .Copy, place = p, type = place_type(b.body, p), span = span} }

@(private)
move_of :: proc(b: ^Builder, p: Place, span: Span) -> Operand {
	t := place_type(b.body, p)
	return {kind = .Move if needs_drop(t) else .Copy, place = p, type = t, span = span}
}

@(private)
compare :: proc(b: ^Builder, op: Op, x, y: Operand, span: Span) -> Operand {
	t := temp(b, sema.t_bool, span)
	assign_value(b, place_of(t), {kind = .Binary, op = op, type = sema.t_bool, a = x, b = y}, span)
	return copy_of(b, place_of(t), span)
}

@(private)
panic_with :: proc(b: ^Builder, message: string, span: Span) {
	args := make([]Operand, 1)
	args[0] = {kind = .Const, type = sema.t_string, span = span, value = new_clone(Expr{kind = .Const_String, type = sema.t_string, str_val = message, span = span})}
	emit(b, {kind = .Builtin, builtin = .Panic, args = args, span = span})
	terminate(b, {kind = .Unreachable, span = span})
}

// Expressions.

// Whether `e` names an `inout` slice parameter. Copying one out would alias an exclusive borrow, so
// reading it as a value lowers to a reborrow instead.
@(private)
is_exclusive_slice :: proc(e: ^Expr) -> bool {
	return e.kind == .Local && e.type.kind == .Slice && e.local.mode == .Inout && e.local.ref == .Mut
}

// Finding a place takes two steps. `prepare` evaluates every index, pointer and temporary in it, left
// to right; `place` then only checks bounds. No user code can run between a bounds check and the
// access it guards.
@(private)
lower_place :: proc(b: ^Builder, e: ^Expr, missing := Missing.Zero) -> Place {
	prepare(b, e)
	return place(b, e, missing)
}

@(private)
prepare :: proc(b: ^Builder, e: ^Expr) {
	hold :: proc(b: ^Builder, e, value: ^Expr) {
		t := temp(b, value.type, value.span)
		lower_into(b, place_of(t), value)
		b.held[e] = t
	}
	#partial switch e.kind {
	case .Local, .Global:
	case .Field: prepare(b, e.a)
	case .Deref: hold(b, e, e.a)
	case .Index:
		prepare(b, e.a)
		if e.a.type.kind == .Map && needs_drop(e.b.type) { b.held[e] = borrow(b, lower_place(b, e.b), false, e.b.span) } else { hold(b, e, e.b) }
	case: hold(b, e, e)
	}
}

// Like `prepare`, but a map that is stored into takes over the key.
@(private)
prepare_target :: proc(b: ^Builder, e: ^Expr) {
	if e.kind != .Index || e.a.type.kind != .Map { prepare(b, e); return }
	prepare(b, e.a)
	t := temp(b, e.b.type, e.b.span)
	lower_into(b, place_of(t), e.b)
	b.held[e] = t
}

// `missing` is what becomes of a key that is not in its map.
@(private)
place :: proc(b: ^Builder, e: ^Expr, missing := Missing.Zero) -> Place {
	inner := Missing.Zero if missing == .Zero else .Panic
	#partial switch e.kind {
	case .Local:
		p := place_of(b.locals[e.local])
		return p if e.local.ref == .None else extend(p, {kind = .Deref})
	case .Global: return Place{local = GLOBAL, global = e.global}
	case .Field:  return extend(place(b, e.a, inner), {kind = .Field, index = e.index})
	case .Deref:  return extend(place_of(held(b, e)), {kind = .Deref})
	case .Index:
		base, i := place(b, e.a, inner), held(b, e)
		if e.a.type.kind == .Map {
			t := temp(b, sema.ref_to(e.type, missing != .Zero), e.span)
			if s := describe(b.body, base); s[0] == '`' { b.body.locals[t].name = fmt.aprintf("%s[_]", s[1:len(s)-1]) }
			key := move_of(b, place_of(i), e.b.span) if missing == .Insert else copy_of(b, place_of(i), e.b.span)
			assign_value(b, place_of(t), {kind = .Lookup, type = b.body.locals[t].type, place = base, a = key, mut = missing != .Zero, missing = missing}, e.span)
			return extend(place_of(t), {kind = .Deref})
		}
		if e.a.type.kind != .Multi_Pointer {
			args := make([]Operand, 1)
			args[0] = copy_of(b, place_of(i), e.b.span)
			lending := b.lending.file != ""
			emit(b, {kind = .Bounds_Check, place = base, args = args, span = b.lending if lending else e.span, lending = lending, fixed = e.a.type.kind == .Array})
		}
		return extend(base, {kind = .Index, local = i})
	}
	return place_of(held(b, e))
}

@(private)
held :: proc(b: ^Builder, e: ^Expr) -> Local_Id {
	id, ok := b.held[e]
	assert(ok, "a place is used before it is prepared")
	return id
}

// Evaluates `e` now. Values read from places are copied or moved into temporaries, so later side
// effects in the same expression cannot change them.
@(private)
lower_operand :: proc(b: ^Builder, e: ^Expr) -> Operand {
	#partial switch e.kind {
	case .Const_Int, .Const_Float, .Const_Bool, .Const_String, .Zero: return {kind = .Const, type = e.type, value = e, span = e.span}
	case .Proc: return {kind = .Proc, type = e.type, inst = e.inst, span = e.span}
	}
	t := temp(b, e.type, e.span)
	lower_into(b, place_of(t), e)
	return move_of(b, place_of(t), e.span)
}

@(private)
borrow :: proc(b: ^Builder, p: Place, mut: bool, span: Span) -> Local_Id {
	t := sema.ref_to(place_type(b.body, p), mut)
	id := temp(b, t, span)
	assign_value(b, place_of(id), {kind = .Ref, type = t, place = p, mut = mut}, span)
	return id
}

@(private)
lower_slice :: proc(b: ^Builder, dest: Place, e: ^Expr) { cut(b, dest, e, prepare_slice(b, e)) }

@(private)
prepare_slice :: proc(b: ^Builder, e: ^Expr) -> (v: Rvalue) {
	prepare(b, e.a)
	v = {kind = .Slice, type = e.type, mut = e.flag}
	if e.b != nil { v.a, v.has_a = lower_operand(b, e.b), true }
	if e.c != nil { v.b, v.has_b = lower_operand(b, e.c), true }
	return
}

@(private)
cut :: proc(b: ^Builder, dest: Place, e: ^Expr, v: Rvalue) {
	v := v
	v.place = place(b, e.a, .Panic if e.flag else .Zero)
	assign_value(b, dest, v, e.span)
}

@(private)
lower_into :: proc(b: ^Builder, dest: Place, e: ^Expr) {
	span := e.span
	switch e.kind {
	case .Invalid: unreachable()
	case .Const_Int, .Const_Float, .Const_Bool, .Const_String, .Zero, .Proc: assign(b, dest, lower_operand(b, e), span)
	case .Local, .Global, .Field, .Index, .Deref:
		p := lower_place(b, e)
		if is_exclusive_slice(e) { assign_value(b, dest, {kind = .Slice, type = e.type, place = p}, span) } else { assign(b, dest, move_of(b, p, span), span) }
	case .Slice: lower_slice(b, dest, e)
	case .Address: assign_value(b, dest, {kind = .Address, type = e.type, place = lower_place(b, e.a, .Panic)}, span)
	case .Unary: assign_value(b, dest, {kind = .Unary, type = e.type, op = e.op, a = lower_operand(b, e.a)}, span)
	case .Binary:
		if e.op == .Cmp_And || e.op == .Cmp_Or {
			t := temp(b, e.type, span)
			lower_into(b, place_of(t), e.a)
			more, done := new_block(b), new_block(b)
			c := copy_of(b, place_of(t), span)
			if e.op == .Cmp_And { branch(b, c, more, done) } else { branch(b, c, done, more) }
			b.at = more
			lower_scoped_into(b, place_of(t), e.b)
			jump(b, done)
			b.at = done
			assign(b, dest, copy_of(b, place_of(t), span), span)
			return
		}
		if e.a.kind == .Zero && !is_scalar(e.a.type) || e.b.kind == .Zero && !is_scalar(e.b.type) || e.a.type.kind == .Slice {
			lower_nil_test(b, dest, e)
			return
		}
		x := lower_operand(b, e.a)
		y := lower_operand(b, e.b)
		assign_value(b, dest, {kind = .Binary, type = e.type, op = e.op, a = x, b = y}, span)
	case .Cast:      assign_value(b, dest, {kind = .Cast, type = e.type, a = lower_operand(b, e.a)}, span)
	case .Transmute: assign_value(b, dest, {kind = .Transmute, type = e.type, a = lower_operand(b, e.a)}, span)
	case .Wrap:      assign_value(b, dest, {kind = .Wrap, type = e.type, a = lower_operand(b, e.a), index = e.index}, span)
	case .Aggregate: lower_aggregate(b, dest, e)
	case .Call:      lower_call(b, dest, true, e)
	case .Builtin:   lower_builtin(b, dest, e.type.kind != .Void, e)
	case .Lookup:
		args := make([]Operand, 2)
		at := new_clone(Expr{kind = .Index, type = e.type.fields[0].type, span = span, a = e.a, b = e.b})
		prepare(b, at)
		found := temp(b, sema.t_bool, span)
		args[0] = copy_of(b, place_of(borrow(b, place(b, e.a), false, span)), span)
		args[1] = copy_of(b, place_of(held(b, at)), e.b.span)
		emit(b, {kind = .Builtin, builtin = .Contains, place = place_of(found), has_place = true, args = args, span = span})
		pair := make([]Operand, 2)
		pair[0], pair[1] = copy_of(b, place(b, at), span), copy_of(b, place_of(found), span)
		assign_value(b, dest, {kind = .Aggregate, type = e.type, ops = pair}, span)
	case .Assert:
		u := lower_place(b, e.a)
		hit, miss, done := new_block(b), new_block(b), new_block(b)
		t := temp(b, e.type, span)
		branch(b, has_variant(b, u, e.index, span), hit, miss)
		b.at = hit
		pair := make([]Operand, 2)
		pair[0], pair[1] = copy_of(b, extend(u, {kind = .Payload, index = e.index}), span), const_bool(true, span)
		assign_value(b, place_of(t), {kind = .Aggregate, type = e.type, ops = pair}, span)
		jump(b, done)
		b.at = miss
		assign(b, place_of(t), zero(e.type, span), span)
		jump(b, done)
		b.at = done
		assign(b, dest, copy_of(b, place_of(t), span), span)
	case .Unwrap:
		u := lower_place(b, e.a)
		hit, miss := new_block(b), new_block(b)
		branch(b, has_variant(b, u, e.index, span), hit, miss)
		b.at = miss
		panic_with(b, "unwrapped a nil value", span)
		b.at = hit
		assign(b, dest, copy_of(b, extend(u, {kind = .Payload, index = e.index}), span), span)
	case .Ternary:
		yes, no, done := new_block(b), new_block(b), new_block(b)
		t := temp(b, e.type, span)
		branch(b, lower_operand(b, e.b), yes, no)
		b.at = yes
		lower_scoped_into(b, place_of(t), e.a)
		jump(b, done)
		b.at = no
		lower_scoped_into(b, place_of(t), e.c)
		jump(b, done)
		b.at = done
		assign(b, dest, move_of(b, place_of(t), span), span)
	case .Or_Else:
		pair := temp(b, e.a.type, span)
		lower_into(b, place_of(pair), e.a)
		yes, no, done := new_block(b), new_block(b), new_block(b)
		t := temp(b, e.type, span)
		branch(b, copy_of(b, extend(place_of(pair), {kind = .Field, index = 1}), span), yes, no)
		b.at = yes
		assign(b, place_of(t), move_of(b, extend(place_of(pair), {kind = .Field, index = 0}), span), span)
		jump(b, done)
		b.at = no
		lower_scoped_into(b, place_of(t), e.b)
		jump(b, done)
		b.at = done
		assign(b, dest, move_of(b, place_of(t), span), span)
	}
}

// For code that only runs on one path: its temporaries must be cleaned up on that path.
@(private)
lower_scoped_into :: proc(b: ^Builder, dest: Place, e: ^Expr) {
	push_brief(b, e.span)
	lower_into(b, dest, e)
	pop_scope(b)
}

@(private)
variant_tag :: proc(t: ^Type, index: int) -> i128 { return i128(index if t.no_nil else index+1) }

@(private)
tag_of :: proc(b: ^Builder, u: Place, span: Span) -> Operand {
	t := temp(b, sema.t_i64, span)
	assign_value(b, place_of(t), {kind = .Tag, type = sema.t_i64, place = u}, span)
	return copy_of(b, place_of(t), span)
}

@(private)
has_variant :: proc(b: ^Builder, u: Place, index: int, span: Span) -> Operand {
	return compare(b, .Cmp_Eq, tag_of(b, u, span), const_int(variant_tag(place_type(b.body, u), index), sema.t_i64, span), span)
}

@(private)
lower_nil_test :: proc(b: ^Builder, dest: Place, e: ^Expr) {
	x := e.a if e.b.kind == .Zero else e.b
	p := lower_place(b, x)
	n: Operand
	if x.type.kind == .Union { n = tag_of(b, p, e.span) } else {
		t := temp(b, sema.t_i64, e.span)
		assign_value(b, place_of(t), {kind = .Len, type = sema.t_i64, place = p}, e.span)
		n = copy_of(b, place_of(t), e.span)
	}
	assign_value(b, dest, {kind = .Binary, type = sema.t_bool, op = e.op, a = n, b = const_int(0, sema.t_i64, e.span)}, e.span)
}

@(private)
lower_aggregate :: proc(b: ^Builder, dest: Place, e: ^Expr) {
	#partial switch e.type.kind {
	case .Slice:
		// The backing array belongs to the enclosing block, so a slice literal can be bound to a name.
		array_type := sema.array_of(e.type.elem, i64(len(e.list)))
		array := new_local(b, {type = array_type, span = e.span})
		outer := len(b.scopes)-1
		for outer > 0 && b.scopes[outer].brief { outer -= 1 }
		append(&b.scopes[outer].items, Scope_Item{local = array})
		lower_aggregate(b, place_of(array), new_clone(Expr{kind = .Aggregate, type = array_type, span = e.span, list = e.list}))
		assign_value(b, dest, {kind = .Slice, type = e.type, place = place_of(array)}, e.span)
		return
	case .Dynamic:
		t := temp(b, e.type, e.span)
		args := make([]Operand, 2)
		args[0], args[1] = const_int(0, sema.t_int, e.span), const_int(i128(len(e.list)), sema.t_int, e.span)
		emit(b, {kind = .Builtin, builtin = .Make, place = place_of(t), has_place = true, args = args, span = e.span})
		for x in e.list {
			push := make([]Operand, 2)
			push[1] = lower_operand(b, x)
			push[0] = copy_of(b, place_of(borrow(b, place_of(t), true, x.span)), x.span)
			emit(b, {kind = .Builtin, builtin = .Append, args = push, span = x.span})
		}
		assign(b, dest, move_of(b, place_of(t), e.span), e.span)
		return
	case .Map:
		t := temp(b, e.type, e.span)
		args := make([]Operand, 1)
		args[0] = const_int(i128(len(e.list)), sema.t_int, e.span)
		emit(b, {kind = .Builtin, builtin = .Make, place = place_of(t), has_place = true, args = args, span = e.span})
		for x, i in e.list {
			key := lower_operand(b, e.keys[i])
			map_set(b, place_of(t), key, lower_operand(b, x), x.span)
		}
		assign(b, dest, move_of(b, place_of(t), e.span), e.span)
		return
	}
	ops := make([]Operand, len(e.list))
	for x, i in e.list {
		if x == nil { ops[i] = zero(e.type.fields[i].type, e.span) } else { ops[i] = lower_operand(b, x) }
	}
	assign_value(b, dest, {kind = .Aggregate, type = e.type, ops = ops}, e.span)
}

@(private)
map_set :: proc(b: ^Builder, m: Place, key, value: Operand, span: Span) {
	args := make([]Operand, 3)
	args[0], args[1], args[2] = copy_of(b, place_of(borrow(b, m, true, span)), span), key, value
	emit(b, {kind = .Builtin, builtin = .Map_Set, args = args, span = span})
}

// Arguments are evaluated left to right, except that `inout` borrows start last. That keeps
// `append(inout xs, len(xs))` valid without weakening any overlap check.
@(private)
lower_args :: proc(b: ^Builder, args: []sema.Arg, params: []Param) -> (ops: []Operand, keep: [dynamic]Local_Id) {
	ops = make([]Operand, len(args))
	keep = make([dynamic]Local_Id)
	slices := make([]Rvalue, len(args))
	for arg, i in args {
		if params[i].mode != .Inout { ops[i] = lower_argument(b, arg, params[i].mode, &keep) } else if cuts(arg.expr) {
			slices[i] = prepare_slice(b, arg.expr)
		} else { prepare(b, arg.expr) }
	}
	for arg, i in args {
		if params[i].mode != .Inout { continue }
		e := arg.expr
		p: Place
		if cuts(e) {
			t := temp(b, e.type, e.span)
			cut(b, place_of(t), e, slices[i])
			p = place_of(t)
		} else {
			b.lending = arg.span
			p = place(b, e, .Panic)
			b.lending = {}
		}
		ops[i] = copy_of(b, place_of(borrow(b, p, true, arg.span)), arg.span)
	}
	return
}

// `inout xs[a:b]` lends the elements; the slice itself is made for the call.
@(private)
cuts :: proc(e: ^Expr) -> bool { return e.kind == .Slice && e.type.kind == .Slice }

@(private)
lower_argument :: proc(b: ^Builder, arg: sema.Arg, mode: Mode, keep: ^[dynamic]Local_Id) -> Operand {
	e := arg.expr
	if mode == .Sink {
		op := lower_operand(b, e)
		return op
	}
	if is_scalar(e.type) {
		if arg.mode != .In || !sema.is_place(e) || is_exclusive_slice(e) { return lower_operand(b, e) }
		// Scalars travel by value, but a borrow written as `in x` still excludes `inout x` in the same call.
		p := lower_place(b, e)
		t := temp(b, e.type, e.span)
		assign(b, place_of(t), copy_of(b, p, e.span), e.span)
		append(keep, borrow(b, p, false, arg.span))
		return copy_of(b, place_of(t), e.span)
	}
	return copy_of(b, place_of(borrow(b, lower_place(b, e), false, arg.span if arg.span.file != "" else e.span)), e.span)
}

@(private)
lower_call :: proc(b: ^Builder, dest: Place, has_dest: bool, e: ^Expr) {
	callee := lower_operand(b, e.a)
	ops, keep := lower_args(b, e.args, e.a.type.params)
	emit(b, {kind = .Call, place = dest, has_place = has_dest && e.type.kind != .Void, callee = callee, args = ops, keep = keep[:], span = e.span})
}

@(private)
lower_builtin :: proc(b: ^Builder, dest: Place, has_dest: bool, e: ^Expr) {
	span := e.span
	keep := make([dynamic]Local_Id)
	s := Stmt{kind = .Builtin, builtin = e.builtin, place = dest, has_place = has_dest, span = span, expr = e}
	#partial switch e.builtin {
	case .Len, .Cap:
		assign_value(b, dest, {kind = .Len if e.builtin == .Len else .Cap, type = e.type, place = lower_place(b, e.args[0].expr)}, span)
		return
	case .Append, .Pop, .Clear:
		s.args = make([]Operand, len(e.args))
		prepare(b, e.args[0].expr)
		for a, i in e.args[1:] { s.args[i+1] = lower_operand(b, a.expr) }
		s.args[0] = copy_of(b, place_of(borrow(b, place(b, e.args[0].expr, .Panic), true, e.args[0].span)), e.args[0].span)
	case .Delete_Key:
		s.args = make([]Operand, 2)
		prepare(b, e.args[0].expr)
		s.args[1] = lower_argument(b, e.args[1], .In, &keep)
		s.args[0] = copy_of(b, place_of(borrow(b, place(b, e.args[0].expr, .Panic), true, e.args[0].span)), e.args[0].span)
	case .Print_To:
		s.args = make([]Operand, len(e.args))
		prepare(b, e.args[0].expr)
		for a, i in e.args[1:] { s.args[i+1] = lower_argument(b, a, .In, &keep) }
		s.args[0] = copy_of(b, place_of(borrow(b, place(b, e.args[0].expr, .Panic), true, e.args[0].span)), e.args[0].span)
	case .Join:
		// Joining is what dropping a thread handle does.
		t := temp(b, e.args[0].expr.type, span)
		lower_into(b, place_of(t), e.args[0].expr)
		return
	case .Spawn, .Delete, .Free, .Make, .New, .Panic, .Exit, .Min, .Max, .Clamp, .Abs:
		s.args = make([]Operand, len(e.args))
		for a, i in e.args { s.args[i] = lower_operand(b, a.expr) }
	case .Assert:
		ok, failed := new_block(b), new_block(b)
		branch(b, lower_operand(b, e.args[0].expr), ok, failed)
		b.at = failed
		push_brief(b, span)
		s.args = make([]Operand, 1)
		s.args[0] = lower_operand(b, e.args[1].expr)
		emit(b, s)
		terminate(b, {kind = .Unreachable, span = span})
		pop(&b.scopes)
		b.at = ok
		return
	case: // reads only
		s.args = make([]Operand, len(e.args))
		for a, i in e.args { s.args[i] = lower_argument(b, a, .In, &keep) }
	}
	s.keep = keep[:]
	emit(b, s)
	if e.builtin == .Panic || e.builtin == .Exit {
		terminate(b, {kind = .Unreachable, span = span})
		b.at = new_block(b)
	}
}

// Statements.

@(private)
lower_block :: proc(b: ^Builder, list: []sema.Stmt, end: Span) {
	push_scope(b, end)
	for s in list { lower_stmt(b, s) }
	pop_scope(b)
}

@(private)
condition :: proc(b: ^Builder, e: ^Expr) -> Operand {
	t := new_local(b, {type = sema.t_bool, span = e.span})
	lower_scoped_into(b, place_of(t), e)
	return copy_of(b, place_of(t), e.span)
}

@(private)
statement_end :: proc(s: sema.Stmt) -> Span { return {s.span.file, max(s.span.start, s.span.end-1), s.span.end} }

@(private)
lower_stmt :: proc(b: ^Builder, s: sema.Stmt) {
	switch s.kind {
	case .Expr:
		push_brief(b, statement_end(s))
		if s.x.type.kind == .Void {
			if s.x.kind == .Call { lower_call(b, {}, false, s.x) } else { lower_builtin(b, {}, false, s.x) }
		} else {
			t := temp(b, s.x.type, s.x.span)
			lower_into(b, place_of(t), s.x)
		}
		pop_scope(b)
	case .Let:
		push_brief(b, statement_end(s))
		id := new_local(b, {name = s.local.name, type = s.local.type, span = s.local.span})
		lower_into(b, place_of(id), s.x)
		pop_scope(b)
		b.locals[s.local] = id
		append(&b.scopes[len(b.scopes)-1].items, Scope_Item{local = id})
	case .Assign:
		push_brief(b, statement_end(s))
		// Every target is located before anything is stored, so no store can redirect another.
		for l in s.lhs { if l != nil { prepare_target(b, l) } }
		for x in s.init { lower_stmt(b, x) }
		values := make([]Operand, len(s.rhs))
		for r, i in s.rhs { values[i] = lower_operand(b, r) }
		for l, i in s.lhs {
			if l == nil { continue }
			if l.kind == .Index && l.a.type.kind == .Map {
				map_set(b, place(b, l.a, .Panic), move_of(b, place_of(held(b, l)), l.b.span), values[i], s.span)
				continue
			}
			p := place(b, l, .Panic)
			if needs_drop(l.type) { emit(b, {kind = .Drop, place = p, span = l.span, overwrites = true}) }
			assign(b, p, values[i], s.span)
		}
		pop_scope(b)
	case .Op_Assign:
		push_brief(b, statement_end(s))
		prepare_target(b, s.x)
		if s.op == .Cmp_And || s.op == .Cmp_Or {
			value := temp(b, s.x.type, s.y.span)
			assign(b, place_of(value), copy_of(b, place(b, s.x), s.x.span), s.x.span)
			more, done := new_block(b), new_block(b)
			c := copy_of(b, place_of(value), s.x.span)
			if s.op == .Cmp_And { branch(b, c, more, done) } else { branch(b, c, done, more) }
			b.at = more
			lower_scoped_into(b, place_of(value), s.y)
			assign(b, place(b, s.x, .Insert), copy_of(b, place_of(value), s.y.span), s.span)
			jump(b, done)
			b.at = done
		} else {
			y := lower_operand(b, s.y)
			p := place(b, s.x, .Insert)
			t := temp(b, s.x.type, s.x.span)
			assign_value(b, place_of(t), {kind = .Binary, type = s.x.type, op = s.op, a = copy_of(b, p, s.x.span), b = y}, s.span)
			assign(b, p, copy_of(b, place_of(t), s.span), s.span)
		}
		pop_scope(b)
	case .Block:
		done := new_block(b)
		b.targets[s.node] = {break_to = done, depth = len(b.scopes)}
		lower_block(b, s.body, s.end)
		jump(b, done)
		b.at = done
	case .If:
		push_scope(b, s.end)
		for i in s.init { lower_stmt(b, i) }
		yes, no, done := new_block(b), new_block(b), new_block(b)
		b.targets[s.node] = {break_to = done, depth = len(b.scopes)}
		branch(b, condition(b, s.x), yes, no)
		b.at = yes
		lower_block(b, s.body, s.end)
		jump(b, done)
		b.at = no
		if s.els != nil { lower_block(b, s.els, statement_end(s)) }
		jump(b, done)
		b.at = done
		pop_scope(b)
	case .For:
		push_scope(b, s.end)
		for i in s.init { lower_stmt(b, i) }
		head, body, step, done := new_block(b), new_block(b), new_block(b), new_block(b)
		b.targets[s.node] = {done, step, len(b.scopes)}
		jump(b, head)
		b.at = head
		if s.x != nil && !(s.x.kind == .Const_Bool && s.x.flag) { branch(b, condition(b, s.x), body, done) } else { jump(b, body) }
		b.at = body
		lower_block(b, s.body, s.end)
		jump(b, step)
		b.at = step
		for p in s.post { lower_stmt(b, p) }
		jump(b, head)
		b.at = done
		pop_scope(b)
	case .For_Range:   lower_range(b, s)
	case .For_Each:    lower_each(b, s)
	case .For_Map:     lower_each_entry(b, s)
	case .Switch:      lower_switch(b, s)
	case .Type_Switch: lower_type_switch(b, s)
	case .Return:      lower_return(b, s)
	case .Break, .Continue:
		t := b.targets[s.target]
		leave(b, t.depth)
		jump(b, t.break_to if s.kind == .Break else t.continue_to)
		b.at = new_block(b)
	case .Defer: append(&b.scopes[len(b.scopes)-1].items, Scope_Item{is_defer = true, deferred = s.body, end = s.end})
	}
}

@(private)
lower_return :: proc(b: ^Builder, s: sema.Stmt) {
	push_brief(b, statement_end(s))
	result := b.body.locals[RETURN].type
	if results := b.body.inst.results; len(results) > 0 {
		// What is returned goes to the named results first, where deferred statements see it.
		values := make([]Operand, len(results))
		bare := s.x == nil
		for r, i in s.rhs { bare &&= r.kind == .Local && r.local == results[i] }
		if s.x != nil {
			t := temp(b, s.x.type, s.x.span)
			lower_into(b, place_of(t), s.x)
			for _, i in results {
				p := extend(place_of(t), {kind = .Field, index = i})
				values[i] = move_of(b, p, s.span)
			}
		} else if !bare {
			for r, i in s.rhs { values[i] = lower_operand(b, r) }
		}
		if !bare {
			for r, i in results {
				p := place_of(b.locals[r])
				if needs_drop(r.type) { emit(b, {kind = .Drop, place = p, span = s.span, overwrites = true}) }
				assign(b, p, values[i], s.span)
			}
		}
		pop_scope(b)
		leave(b, 1)
		for r, i in results {
			p := place_of(b.locals[r])
			values[i] = move_of(b, p, s.span)
		}
		if len(results) == 1 { assign(b, place_of(RETURN), values[0], s.span) } else {
			assign_value(b, place_of(RETURN), {kind = .Aggregate, type = result, ops = values}, s.span)
		}
		leave(b, 0, 1)
		terminate(b, {kind = .Return, span = s.span})
		b.at = new_block(b)
		return
	}
	if s.x != nil {
		lower_into(b, place_of(RETURN), s.x)
	} else if len(s.rhs) == 1 {
		lower_into(b, place_of(RETURN), s.rhs[0])
	} else if len(s.rhs) > 1 {
		ops := make([]Operand, len(s.rhs))
		for r, i in s.rhs { ops[i] = lower_operand(b, r) }
		assign_value(b, place_of(RETURN), {kind = .Aggregate, type = result, ops = ops}, s.span)
	}
	pop_scope(b)
	leave(b, 0)
	terminate(b, {kind = .Return, span = s.span})
	b.at = new_block(b)
}

@(private)
step :: proc(b: ^Builder, l: Local_Id, span: Span) {
	assign_value(b, place_of(l), {kind = .Binary, op = .Add, type = b.body.locals[l].type, a = copy_of(b, place_of(l), span), b = const_int(1, b.body.locals[l].type, span)}, span)
}

@(private)
lower_range :: proc(b: ^Builder, s: sema.Stmt) {
	push_scope(b, s.end)
	for i in s.init { lower_stmt(b, i) }
	t := s.x.type
	counter, last := temp(b, t, s.x.span), temp(b, t, s.y.span)
	lower_scoped_into(b, place_of(counter), s.x)
	lower_scoped_into(b, place_of(last), s.y)
	index := temp(b, sema.t_int, s.span)
	if s.index != nil { assign(b, place_of(index), const_int(0, sema.t_int, s.span), s.span) }
	head, body, next, done := new_block(b), new_block(b), new_block(b), new_block(b)
	b.targets[s.node] = {done, next, len(b.scopes)}
	jump(b, head)
	b.at = head
	c, l := copy_of(b, place_of(counter), s.x.span), copy_of(b, place_of(last), s.y.span)
	cond := new_local(b, {type = sema.t_bool, span = s.span})
	assign_value(b, place_of(cond), {kind = .Binary, op = .Lt_Eq if s.inclusive else .Lt, type = sema.t_bool, a = c, b = l}, s.span)
	branch(b, copy_of(b, place_of(cond), s.span), body, done)
	b.at = body
	push_scope(b, s.end)
	bind_loop_value(b, s.local, copy_of(b, place_of(counter), s.span))
	if s.index != nil { bind_loop_value(b, s.index, copy_of(b, place_of(index), s.span)) }
	lower_block(b, s.body, s.end)
	pop_scope(b)
	jump(b, next)
	b.at = next
	if s.inclusive {
		// Stop before stepping past the last value: it may be the largest one its type can hold.
		more := new_block(b)
		assign_value(b, place_of(cond), {kind = .Binary, op = .Lt, type = sema.t_bool, a = c, b = l}, s.span)
		branch(b, copy_of(b, place_of(cond), s.span), more, done)
		b.at = more
	}
	step(b, counter, s.span)
	if s.index != nil { step(b, index, s.span) }
	jump(b, head)
	b.at = done
	pop_scope(b)
}

@(private)
bind_loop_value :: proc(b: ^Builder, l: ^sema.Local, op: Operand) {
	id := declare(b, l)
	assign(b, place_of(id), op, l.span)
	append(&b.scopes[len(b.scopes)-1].items, Scope_Item{local = id})
}

@(private)
lower_each :: proc(b: ^Builder, s: sema.Stmt) {
	push_scope(b, s.end)
	for i in s.init { lower_stmt(b, i) }
	mut := s.local.ref == .Mut
	seq := lower_place(b, s.x, .Panic if mut else .Zero)
	// Borrow the sequence for the whole loop: it can neither change length nor move under it.
	if mut || s.x.type.kind == .Array { seq = extend(place_of(borrow(b, seq, mut, s.x.span)), {kind = .Deref}) } else {
		t := temp(b, sema.slice_of(s.x.type.elem), s.x.span)
		assign_value(b, place_of(t), {kind = .Slice, type = b.body.locals[t].type, place = seq}, s.x.span)
		seq = place_of(t)
	}
	index := temp(b, sema.t_int, s.span)
	assign(b, place_of(index), const_int(0, sema.t_int, s.span), s.span)
	head, body, next, done := new_block(b), new_block(b), new_block(b), new_block(b)
	b.targets[s.node] = {done, next, len(b.scopes)}
	jump(b, head)
	b.at = head
	n := const_int(i128(s.x.type.count), sema.t_int, s.span)
	if s.x.type.kind != .Array {
		count := new_local(b, {type = sema.t_int, span = s.span})
		assign_value(b, place_of(count), {kind = .Len, type = sema.t_int, place = seq}, s.x.span)
		n = copy_of(b, place_of(count), s.span)
	}
	cond := new_local(b, {type = sema.t_bool, span = s.span})
	assign_value(b, place_of(cond), {kind = .Binary, op = .Lt, type = sema.t_bool, a = copy_of(b, place_of(index), s.span), b = n}, s.span)
	branch(b, copy_of(b, place_of(cond), s.span), body, done)
	b.at = body
	push_scope(b, s.end)
	elem := extend(seq, {kind = .Index, local = index})
	if s.local.ref == .None { bind_loop_value(b, s.local, copy_of(b, elem, s.x.span)) } else {
		id := declare(b, s.local)
		assign_value(b, place_of(id), {kind = .Ref, type = b.body.locals[id].type, place = elem, mut = mut}, s.x.span)
		append(&b.scopes[len(b.scopes)-1].items, Scope_Item{local = id})
	}
	if s.index != nil { bind_loop_value(b, s.index, copy_of(b, place_of(index), s.span)) }
	lower_block(b, s.body, s.end)
	pop_scope(b)
	jump(b, next)
	b.at = next
	step(b, index, s.span)
	jump(b, head)
	b.at = done
	pop_scope(b)
}

// Entries come in the order they were put in.
@(private)
lower_each_entry :: proc(b: ^Builder, s: sema.Stmt) {
	push_scope(b, s.end)
	for i in s.init { lower_stmt(b, i) }
	mut := s.index != nil && s.index.ref == .Mut
	m := lower_place(b, s.x, .Panic if mut else .Zero)
	m = extend(place_of(borrow(b, m, mut, s.x.span)), {kind = .Deref})
	at := temp(b, sema.t_int, s.span)
	assign(b, place_of(at), const_int(0, sema.t_int, s.span), s.span)
	head, body, next, done := new_block(b), new_block(b), new_block(b), new_block(b)
	b.targets[s.node] = {done, next, len(b.scopes)}
	jump(b, head)
	b.at = head
	assign_value(b, place_of(at), {kind = .Next, type = sema.t_int, place = m, a = copy_of(b, place_of(at), s.span)}, s.x.span)
	cond := new_local(b, {type = sema.t_bool, span = s.span})
	assign_value(b, place_of(cond), {kind = .Binary, op = .Gt_Eq, type = sema.t_bool, a = copy_of(b, place_of(at), s.span), b = const_int(0, sema.t_int, s.span)}, s.span)
	branch(b, copy_of(b, place_of(cond), s.span), body, done)
	b.at = body
	push_scope(b, s.end)
	part :: proc(b: ^Builder, l: ^sema.Local, p: Place, span: Span) {
		if l.ref == .None { bind_loop_value(b, l, copy_of(b, p, span)); return }
		id := declare(b, l)
		assign_value(b, place_of(id), {kind = .Ref, type = b.body.locals[id].type, place = p, mut = l.ref == .Mut}, span)
		append(&b.scopes[len(b.scopes)-1].items, Scope_Item{local = id})
	}
	part(b, s.local, extend(m, {kind = .Key, local = at}), s.x.span)
	if s.index != nil { part(b, s.index, extend(m, {kind = .Value, local = at}), s.x.span) }
	lower_block(b, s.body, s.end)
	pop_scope(b)
	jump(b, next)
	b.at = next
	step(b, at, s.span)
	jump(b, head)
	b.at = done
	pop_scope(b)
}

@(private)
lower_switch :: proc(b: ^Builder, s: sema.Stmt) {
	push_scope(b, s.end)
	for i in s.init { lower_stmt(b, i) }
	x := temp(b, s.x.type, s.x.span)
	// Text that is looked at lives as long as the switch.
	if sema.has_borrow(s.x.type) { lower_into(b, place_of(x), s.x) } else { lower_scoped_into(b, place_of(x), s.x) }
	done := new_block(b)
	b.targets[s.node] = {break_to = done, depth = len(b.scopes)}
	bodies := make([]Block_Id, len(s.cases))
	default := -1
	for c, i in s.cases {
		bodies[i] = new_block(b)
		if c.is_default { default = i }
	}
	test :: proc(b: ^Builder, op: Op, x: Local_Id, e: ^Expr, yes, no: Block_Id) {
		t := new_local(b, {type = sema.t_bool, span = e.span})
		push_brief(b, e.span)
		y := lower_operand(b, e)
		assign_value(b, place_of(t), {kind = .Binary, op = op, type = sema.t_bool, a = copy_of(b, place_of(x), e.span), b = y}, e.span)
		pop_scope(b)
		branch(b, copy_of(b, place_of(t), e.span), yes, no)
	}
	for c, i in s.cases {
		for v in c.values {
			next := new_block(b)
			if v.hi == nil { test(b, .Cmp_Eq, x, v.lo, bodies[i], next) } else {
				upper := new_block(b)
				test(b, .Gt_Eq, x, v.lo, upper, next)
				b.at = upper
				test(b, .Lt_Eq if v.inclusive else .Lt, x, v.hi, bodies[i], next)
			}
			b.at = next
		}
	}
	if default >= 0 { jump(b, bodies[default]) } else if s.exhaustive { panic_with(b, "enum holds a value outside of its members", s.x.span) } else { jump(b, done) }
	for c, i in s.cases {
		b.at = bodies[i]
		lower_block(b, c.body, s.end)
		jump(b, done)
	}
	b.at = done
	pop_scope(b)
}

@(private)
lower_type_switch :: proc(b: ^Builder, s: sema.Stmt) {
	push_scope(b, s.end)
	changes := false
	for c in s.cases { if c.binding != nil && c.binding.ref == .Mut { changes = true } }
	u := lower_place(b, s.x, .Panic if changes else .Zero)
	tag := tag_of(b, u, s.x.span)
	done := new_block(b)
	b.targets[s.node] = {break_to = done, depth = len(b.scopes)}
	values := make([dynamic]i128)
	targets := make([dynamic]Block_Id)
	default := done
	bodies := make([]Block_Id, len(s.cases))
	for c, i in s.cases {
		bodies[i] = new_block(b)
		if c.is_default { default = bodies[i] }
		for v in c.variants {
			append(&values, variant_tag(s.x.type, v) if v >= 0 else 0)
			append(&targets, bodies[i])
		}
	}
	if s.exhaustive { default = new_block(b) }
	append(&targets, default)
	terminate(b, {kind = .Switch, cond = tag, values = values[:], targets = targets[:], span = s.x.span})
	if s.exhaustive {
		b.at = default
		panic_with(b, "union holds none of its variants", s.x.span)
	}
	for c, i in s.cases {
		b.at = bodies[i]
		push_scope(b, s.end)
		if l := c.binding; l != nil {
			payload := len(c.variants) == 1 && c.variants[0] >= 0
			p := extend(u, {kind = .Payload, index = c.variants[0]}) if payload else u
			if l.ref == .None { bind_loop_value(b, l, copy_of(b, p, s.x.span)) } else {
				id := declare(b, l)
				assign_value(b, place_of(id), {kind = .Ref, type = b.body.locals[id].type, place = p, mut = l.ref == .Mut}, s.x.span)
				append(&b.scopes[len(b.scopes)-1].items, Scope_Item{local = id})
			}
		}
		lower_block(b, c.body, s.end)
		pop_scope(b)
		jump(b, done)
	}
	b.at = done
	pop_scope(b)
}
