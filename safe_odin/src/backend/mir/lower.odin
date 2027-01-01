package mir

import "std:fmt"
import "std:strings"
import "sema"

@(private)
Scope_Item :: struct {
	local:    Local_Id,
	is_defer: bool,
	deferred: List, // of `Checker.stmts`: what a `defer` runs
	end:      Span,
	number:   int,  // of a `defer`, in the order they were met
	lowered:  bool, // whether what it runs was lowered before
}

@(private)
Scope :: struct {
	items: [dynamic]Scope_Item,
	end:   Span,
	brief: bool, // of a statement or a part of one, not of a block
	fork:  bool, // of code that only runs on one of the ways out of `entry`
	entry: Block_Id,
}

@(private)
Target :: struct {
	break_to:    Block_Id,
	continue_to: Block_Id,
	depth:       int, // number of scopes that stay open after leaving
}

@(private)
Builder :: struct {
	body:    Body,
	at:      Block_Id,
	scopes:  [dynamic]Scope,
	targets: map[sema.Node_Id]Target,
	locals:  map[sema.Local_Id]Local_Id,
	held:    map[Expr_Id]Local_Id, // see `prepare`
	lending: Span, // the `inout` argument whose place is being found

	// Ways out of a scope that go to the same block run the same deferred code, so they share it. See `leave`.
	apart:     bool, // not here, though
	defers:    int,
	shared:    map[[2]int]Block_Id, // where the `defer` with this number runs on the way to this block
	exit:      Block_Id,            // where the results are returned, when all that was deferred has run; or 0
	depth:     int,                 // of deferred code that runs deferred code
	repeating: bool,
	since:     int, // the number of blocks when that began
}

// `apart` gives each way out of a scope its own copy of what is deferred.
@(private)
lower_proc :: proc(inout c: Checker, inst: Inst_Id, apart: bool) -> Body {
	b: Builder
	b.apart = apart
	b.body.inst = inst
	b.body.name = c.insts[inst].cname
	params, results := c.insts[inst].params, c.insts[inst].results
	code, end := c.insts[inst].body, c.insts[inst].end
	result := c.types.all[c.insts[inst].type].result
	append(inout b.body.locals, Local{name = "_ret", type = result, span = c.insts[inst].span})
	b.at = new_block(inout b)
	push_scope(inout b, end)
	for i in 0..<int(params.count) {
		p := variable_at(c, params, i)
		id := new_local(inout b, Local{name = c.locals[p].name, type = storage_type(inout c, p), span = c.locals[p].span, param = true, mode = c.locals[p].mode})
		b.locals[p] = id
		own(inout b, 0, id)
	}
	b.body.params = int(params.count)
	for i in 0..<int(results.count) {
		r := variable_at(c, results, i)
		l := c.locals[r]
		id := declare(inout c, inout b, r)
		assign(inout b, place_of(id), zero(inout c, l.type, l.span), l.span)
		own(inout b, 0, id)
	}
	push_scope(inout b, end)
	lower_list(inout c, inout b, code)
	if kind_of(c, result) == .Void { finish_return(inout c, inout b, end) } else {
		pop_scope(inout c, inout b)
		pop_scope(inout c, inout b)
		terminate(inout b, Terminator{kind = .Missing_Return, span = end})
	}
	return b.body
}

@(private)
lower_globals :: proc(inout c: Checker, pkg: Package_Id) -> (Body, bool) {
	b: Builder
	some := false
	for i in 0..<len(c.infos[pkg].order) {
		id := c.infos[pkg].order[i]
		e := c.entities[id]
		if e.kind != .Global || e.pkg != pkg || e.value == 0 || c.exprs[e.value].kind == .Zero { continue }
		if !some {
			some = true
			b.body.name = strings.leak(sema.component("package init"))
			append(inout b.body.locals, Local{name = "_ret", type = sema.T_VOID, span = e.span})
			b.at = new_block(inout b)
			push_scope(inout b, e.span)
		}
		lower_into(inout c, inout b, Place{local = GLOBAL, global = id}, e.value)
	}
	if some {
		pop_scope(inout c, inout b)
		terminate(inout b, Terminator{kind = .Return})
	}
	return b.body, some
}

@(private)
variable_at :: proc(c: Checker, l: List, i: int) -> sema.Local_Id { return c.variables[int(l.first)+i] }

// Blocks, scopes and temporaries.

@(private)
new_block :: proc(inout b: Builder) -> Block_Id {
	append(inout b.body.blocks, Basic_Block{})
	return Block_Id(len(b.body.blocks) - 1)
}

@(private)
emit :: proc(inout b: Builder, s: Stmt) { append(inout b.body.blocks[b.at].stmts, s) }

@(private)
terminate :: proc(inout b: Builder, t: Terminator) {
	if b.body.blocks[b.at].term.kind == .None { b.body.blocks[b.at].term = t }
}

@(private)
jump :: proc(inout b: Builder, to: Block_Id, span := Span{}) {
	terminate(inout b, Terminator{kind = .Goto, span = span, targets = keep_targets(inout b.body, {to})})
}

@(private)
branch :: proc(inout b: Builder, cond: Operand, yes, no: Block_Id) {
	terminate(inout b, Terminator{kind = .Branch, cond = cond, targets = keep_targets(inout b.body, {yes, no}), span = cond.span})
}

@(private)
new_local :: proc(inout b: Builder, l: Local) -> Local_Id {
	append(inout b.body.locals, l)
	return Local_Id(len(b.body.locals) - 1)
}

// Its type here: what is a borrow of a place there has a type of its own.
@(private)
storage_type :: proc(inout c: Checker, id: sema.Local_Id) -> Type_Id {
	l := c.locals[id]
	return l.type if l.ref == .None else sema.ref_to(inout c, l.type, l.ref == .Mut)
}

@(private)
declare :: proc(inout c: Checker, inout b: Builder, l: sema.Local_Id) -> Local_Id {
	t := storage_type(inout c, l)
	id := new_local(inout b, Local{name = c.locals[l].name, type = t, span = c.locals[l].span})
	b.locals[l] = id
	return id
}

// Makes a scope clean up the local.
@(private)
own :: proc(inout b: Builder, scope: int, id: Local_Id) { append(inout b.scopes[scope].items, Scope_Item{local = id}) }

// A temporary lives until the end of the statement being lowered.
@(private)
temp :: proc(inout b: Builder, t: Type_Id, span: Span) -> Local_Id {
	id := new_local(inout b, Local{type = t, span = span})
	own(inout b, len(b.scopes)-1, id)
	return id
}

@(private)
push_scope :: proc(inout b: Builder, end: Span) { append(inout b.scopes, Scope{end = end}) }

@(private)
push_brief :: proc(inout b: Builder, end: Span) { append(inout b.scopes, Scope{end = end, brief = true}) }

@(private)
pop_scope :: proc(inout c: Checker, inout b: Builder) {
	leave(inout c, inout b, len(b.scopes)-1)
	pop(inout b.scopes)
}

// Closes the `count` innermost scopes and goes to `to`.
@(private)
close_scopes :: proc(inout c: Checker, inout b: Builder, count: int, to: Block_Id) {
	leave(inout c, inout b, len(b.scopes)-count, to = to)
	for _ in 0..<count { pop(inout b.scopes) }
}

// Emits the cleanup of every scope from the innermost down to `depth`, without closing them, and then goes to `to`
// if that is not 0. `span` is that of a `return`.
//
// From the first `defer` on, the way to `to` is the same for all that pass there: the scopes below cannot
// change any more while the ones above are open. So it is lowered once, and everybody else jumps into it, for as long
// as `split_ways` finds nothing that speaks against it.
@(private)
leave :: proc(inout c: Checker, inout b: Builder, depth: int, from := max(int), to := Block_Id(0), span := Span{}) {
	region := -1
	for i := min(len(b.scopes), from) - 1; i >= depth; i -= 1 {
		end := b.scopes[i].end
		first := len(b.body.cleanups)
		for j := len(b.scopes[i].items) - 1; j >= 0; j -= 1 {
			item := b.scopes[i].items[j]
			if item.is_defer {
				emit_cleanup(inout b, first, end)
				if to != 0 && !b.apart {
					key := [2]int{item.number, int(to)}
					end_region(inout b, region)
					if known, ok := b.shared[key]; ok { jump(inout b, known, span); return }
					start := new_block(inout b)
					b.shared[key] = start
					region = len(b.body.regions)
					append(inout b.body.regions, Region{number = item.number, depth = b.depth, first = start, local = Local_Id(len(b.body.locals))})
					jump(inout b, start, span)
					b.at = start
				}
				lower_deferred(inout c, inout b, i, j)
				first = len(b.body.cleanups)
				continue
			}
			append(inout b.body.cleanups, u32(item.local)*2+(1 if needs_drop(c, b.body.locals[item.local].type) else 0))
		}
		emit_cleanup(inout b, first, end)
	}
	end_region(inout b, region)
	if to != 0 { jump(inout b, to, span) }
}

@(private)
end_region :: proc(inout b: Builder, region: int) {
	if region < 0 { return }
	b.body.regions[region].end, b.body.regions[region].last = Block_Id(len(b.body.blocks)), Local_Id(len(b.body.locals))
	b.body.regions[region].inner = len(b.body.regions) - region - 1
}

@(private)
lower_deferred :: proc(inout c: Checker, inout b: Builder, scope, index: int) {
	if b.body.copies+(len(b.body.blocks)-b.since if b.repeating else 0) > MAX_COPIES { b.body.copies = MAX_COPIES + 1 }
	if b.body.copies > MAX_COPIES { return }
	item := b.scopes[scope].items[index]
	b.scopes[scope].items[index].lowered = true
	again := item.lowered && !b.repeating
	if again { b.repeating, b.since = true, len(b.body.blocks) }
	b.depth += 1
	lower_block(inout c, inout b, item.deferred, item.end)
	b.depth -= 1
	if again {
		b.body.copies += len(b.body.blocks) - b.since + 1
		b.repeating = false
	}
}

// Whether something is deferred in the scopes from `depth` on.
@(private)
has_deferred :: proc(b: Builder, depth: int) -> bool {
	for i in depth..<len(b.scopes) { for item in b.scopes[i].items { if item.is_defer { return true } } }
	return false
}

// For all that was added to the cleanups since there were `first`.
@(private)
emit_cleanup :: proc(inout b: Builder, first: int, span: Span) {
	count := len(b.body.cleanups) - first
	if count > 0 { emit(inout b, Stmt{kind = .Leave, args = List{u32(first), u32(count)}, span = span}) }
}

@(private)
assign :: proc(inout b: Builder, p: Place, op: Operand, span: Span) {
	emit(inout b, Stmt{kind = .Assign, place = p, value = Rvalue{kind = .Use, type = op.type, a = op}, span = span})
}

@(private)
assign_value :: proc(inout b: Builder, p: Place, v: Rvalue, span: Span) { emit(inout b, Stmt{kind = .Assign, place = p, value = v, span = span}) }

@(private)
constant :: proc(inout c: Checker, e: Expr) -> Operand { return Operand{kind = .Const, type = e.type, span = e.span, value = sema.keep(inout c, e)} }

@(private)
zero :: proc(inout c: Checker, t: Type_Id, span: Span) -> Operand { return constant(inout c, Expr{kind = .Zero, type = t, span = span}) }

@(private)
const_int :: proc(inout c: Checker, v: int, t: Type_Id, span: Span) -> Operand {
	return constant(inout c, Expr{kind = .Const_Int, type = t, int_val = sema.wide(v), span = span})
}

@(private)
const_bool :: proc(inout c: Checker, v: bool, span: Span) -> Operand {
	return constant(inout c, Expr{kind = .Const_Bool, type = sema.T_BOOL, flag = v, span = span})
}

@(private)
copy_of :: proc(c: Checker, b: Builder, p: Place, span: Span) -> Operand { return Operand{kind = .Copy, place = p, type = place_type(c, b.body, p), span = span} }

@(private)
move_of :: proc(c: Checker, b: Builder, p: Place, span: Span) -> Operand {
	t := place_type(c, b.body, p)
	return Operand{kind = .Move if needs_drop(c, t) else .Copy, place = p, type = t, span = span}
}

@(private)
compare :: proc(c: Checker, inout b: Builder, op: Op, x, y: Operand, span: Span) -> Operand {
	t := temp(inout b, sema.T_BOOL, span)
	assign_value(inout b, place_of(t), Rvalue{kind = .Binary, op = op, type = sema.T_BOOL, a = x, b = y}, span)
	return copy_of(c, b, place_of(t), span)
}

@(private)
panic_with :: proc(inout c: Checker, inout b: Builder, message: string, span: Span) {
	text := constant(inout c, Expr{kind = .Const_String, type = sema.T_STRING, str_val = message, span = span})
	emit(inout b, Stmt{kind = .Builtin, builtin = .Panic, args = keep_operands(inout b.body, {text}), span = span})
	terminate(inout b, Terminator{kind = .Unreachable, span = span})
}

// Expressions.

// Finding a place takes two steps. `prepare` evaluates every index, pointer and temporary in it, left
// to right; `place` then only checks bounds. No user code can run between a bounds check and the
// access it guards.
@(private)
lower_place :: proc(inout c: Checker, inout b: Builder, e: Expr_Id, missing := Missing.Zero) -> Place {
	prepare(inout c, inout b, e)
	return place(inout c, inout b, e, missing)
}

@(private)
hold :: proc(inout c: Checker, inout b: Builder, e, value: Expr_Id) {
	t := temp(inout b, c.exprs[value].type, c.exprs[value].span)
	lower_into(inout c, inout b, place_of(t), value)
	b.held[e] = t
}

@(private)
prepare :: proc(inout c: Checker, inout b: Builder, e: Expr_Id) {
	x := c.exprs[e]
	#partial switch x.kind {
	case .Local, .Global:
	case .Field: prepare(inout c, inout b, x.a)
	case .Deref: hold(inout c, inout b, e, x.a)
	case .Index:
		prepare(inout c, inout b, x.a)
		if type_kind(c, x.a) == .Map && needs_drop(c, c.exprs[x.b].type) {
			key, span := lower_place(inout c, inout b, x.b), c.exprs[x.b].span
			id := borrow(inout c, inout b, key, false, span)
			b.held[e] = id
		} else { hold(inout c, inout b, e, x.b) }
	case: hold(inout c, inout b, e, e)
	}
}

// Like `prepare`, but a map that is stored into takes over the key.
@(private)
prepare_target :: proc(inout c: Checker, inout b: Builder, e: Expr_Id) {
	x := c.exprs[e]
	if x.kind != .Index || type_kind(c, x.a) != .Map { prepare(inout c, inout b, e); return }
	prepare(inout c, inout b, x.a)
	hold(inout c, inout b, e, x.b)
}

@(private)
type_kind :: proc(c: Checker, e: Expr_Id) -> sema.Type_Kind { return kind_of(c, c.exprs[e].type) }

// `missing` is what becomes of a key that is not in its map.
@(private)
place :: proc(inout c: Checker, inout b: Builder, e: Expr_Id, missing := Missing.Zero) -> Place {
	x := c.exprs[e]
	inner := Missing.Zero if missing == .Zero else .Panic
	#partial switch x.kind {
	case .Local:
		p := place_of(b.locals[x.local])
		return p if c.locals[x.local].ref == .None else extend(inout b.body, p, Proj{kind = .Deref})
	case .Global: return Place{local = GLOBAL, global = x.global}
	case .Field:
		p := place(inout c, inout b, x.a, inner)
		return extend(inout b.body, p, Proj{kind = .Field, index = x.index})
	case .Deref:
		p := place_of(held(b, e))
		return extend(inout b.body, p, Proj{kind = .Deref})
	case .Index:
		base := place(inout c, inout b, x.a, inner)
		i := held(b, e)
		of := type_kind(c, x.a)
		at := c.exprs[x.b].span
		if of == .Map {
			type := sema.ref_to(inout c, x.type, missing != .Zero)
			t := temp(inout b, type, x.span)
			s := describe(c, b.body, base)
			if s[0] == '`' { b.body.locals[t].name = strings.leak(fmt.aprintf("%s[_]", s[1:len(s)-1])) }
			key := move_of(c, b, place_of(i), at) if missing == .Insert else copy_of(c, b, place_of(i), at)
			assign_value(inout b, place_of(t), Rvalue{kind = .Lookup, type = type, place = base, a = key, mut = missing != .Zero, missing = missing}, x.span)
			return extend(inout b.body, place_of(t), Proj{kind = .Deref})
		}
		if of != .Multi_Pointer {
			index := copy_of(c, b, place_of(i), at)
			lending := b.lending.file != ""
			emit(inout b, Stmt{kind = .Bounds_Check, place = base, args = keep_operands(inout b.body, {index}), span = b.lending if lending else x.span, lending = lending, fixed = of == .Array})
		}
		number := 0
		if n := c.exprs[x.b]; n.kind == .Const_Int && is_index(n.int_val) { number = int(n.int_val.lo) + 1 }
		return extend(inout b.body, base, Proj{kind = .Index, local = i, index = number})
	}
	return place_of(held(b, e))
}

@(private)
is_index :: proc(v: Wide) -> bool { return v.hi == 0 && v.lo < 1<<40 }

@(private)
held :: proc(b: Builder, e: Expr_Id) -> Local_Id {
	id, ok := b.held[e]
	assert(ok, "a place is used before it is prepared")
	return id
}

// Evaluates `e` now. Values read from places are copied or moved into temporaries, so later side
// effects in the same expression cannot change them.
@(private)
lower_operand :: proc(inout c: Checker, inout b: Builder, e: Expr_Id) -> Operand {
	x := c.exprs[e]
	#partial switch x.kind {
	case .Const_Int, .Const_Float, .Const_Bool, .Const_String, .Zero: return Operand{kind = .Const, type = x.type, value = e, span = x.span}
	case .Proc: return Operand{kind = .Proc, type = x.type, inst = x.inst, span = x.span}
	}
	t := temp(inout b, x.type, x.span)
	lower_into(inout c, inout b, place_of(t), e)
	return move_of(c, b, place_of(t), x.span)
}

@(private)
borrow :: proc(inout c: Checker, inout b: Builder, p: Place, mut: bool, span: Span) -> Local_Id {
	of := place_type(c, b.body, p)
	t := sema.ref_to(inout c, of, mut)
	id := temp(inout b, t, span)
	assign_value(inout b, place_of(id), Rvalue{kind = .Ref, type = t, place = p, mut = mut}, span)
	return id
}

// A borrow of `p` to be handed over.
@(private)
lend :: proc(inout c: Checker, inout b: Builder, p: Place, mut: bool, span: Span) -> Operand {
	id := borrow(inout c, inout b, p, mut, span)
	return copy_of(c, b, place_of(id), span)
}

@(private)
prepare_slice :: proc(inout c: Checker, inout b: Builder, e: Expr) -> Rvalue {
	prepare(inout c, inout b, e.a)
	v := Rvalue{kind = .Slice, type = e.type, mut = e.flag}
	if e.b != 0 { v.a, v.has_a = lower_operand(inout c, inout b, e.b), true }
	if e.c != 0 { v.b, v.has_b = lower_operand(inout c, inout b, e.c), true }
	return v
}

@(private)
cut :: proc(inout c: Checker, inout b: Builder, dest: Place, e: Expr, prepared: Rvalue) {
	v := prepared
	v.place = place(inout c, inout b, e.a, .Panic if e.flag else .Zero)
	assign_value(inout b, dest, v, e.span)
}

@(private)
lower_into :: proc(inout c: Checker, inout b: Builder, dest: Place, id: Expr_Id) {
	e := c.exprs[id]
	span := e.span
	switch e.kind {
	case .Invalid: panic("an invalid expression reached the lowering")
	case .Const_Int, .Const_Float, .Const_Bool, .Const_String, .Zero, .Proc: assign(inout b, dest, lower_operand(inout c, inout b, id), span)
	case .Local, .Global, .Field, .Index, .Deref:
		p := lower_place(inout c, inout b, id)
		// Copying an `inout` slice parameter out would alias an exclusive borrow, so reading it as a
		// value is a reborrow instead.
		if sema.is_exclusive_slice(c, e) { assign_value(inout b, dest, Rvalue{kind = .Slice, type = e.type, place = p}, span) } else { assign(inout b, dest, move_of(c, b, p, span), span) }
	case .Slice:
		v := prepare_slice(inout c, inout b, e)
		cut(inout c, inout b, dest, e, v)
	case .Address: assign_value(inout b, dest, Rvalue{kind = .Address, type = e.type, place = lower_place(inout c, inout b, e.a, .Panic)}, span)
	case .Unary:   assign_value(inout b, dest, Rvalue{kind = .Unary, type = e.type, op = e.op, a = lower_operand(inout c, inout b, e.a)}, span)
	case .Binary:
		if e.op == .Cmp_And || e.op == .Cmp_Or {
			t := temp(inout b, e.type, span)
			lower_into(inout c, inout b, place_of(t), e.a)
			lower_rest(inout c, inout b, e.op, t, e.b, span)
			assign(inout b, dest, copy_of(c, b, place_of(t), span), span)
			return
		}
		if is_big_zero(c, e.a) || is_big_zero(c, e.b) || type_kind(c, e.a) == .Slice {
			lower_nil_test(inout c, inout b, dest, e)
			return
		}
		x := lower_operand(inout c, inout b, e.a)
		y := lower_operand(inout c, inout b, e.b)
		assign_value(inout b, dest, Rvalue{kind = .Binary, type = e.type, op = e.op, a = x, b = y}, span)
	case .Cast:      assign_value(inout b, dest, Rvalue{kind = .Cast, type = e.type, a = lower_operand(inout c, inout b, e.a)}, span)
	case .Transmute: assign_value(inout b, dest, Rvalue{kind = .Transmute, type = e.type, a = lower_operand(inout c, inout b, e.a)}, span)
	case .Wrap:      assign_value(inout b, dest, Rvalue{kind = .Wrap, type = e.type, a = lower_operand(inout c, inout b, e.a), index = e.index}, span)
	case .Aggregate: lower_aggregate(inout c, inout b, dest, e)
	case .Call:      lower_call(inout c, inout b, dest, true, e)
	case .Builtin:   lower_builtin(inout c, inout b, dest, kind_of(c, e.type) != .Void, id)
	case .Lookup:
		value := sema.field_of(c.types, e.type, 0).type
		at := sema.keep(inout c, Expr{kind = .Index, type = value, span = span, a = e.a, b = e.b})
		prepare(inout c, inout b, at)
		found := temp(inout b, sema.T_BOOL, span)
		m := place(inout c, inout b, e.a)
		table := lend(inout c, inout b, m, false, span)
		key := copy_of(c, b, place_of(held(b, at)), c.exprs[e.b].span)
		emit(inout b, Stmt{kind = .Builtin, builtin = .Contains, place = place_of(found), has_place = true, args = keep_operands(inout b.body, {table, key}), span = span})
		p := place(inout c, inout b, at)
		assign_pair(inout b, dest, e.type, copy_of(c, b, p, span), copy_of(c, b, place_of(found), span), span)
	case .Assert:
		u := lower_place(inout c, inout b, e.a)
		hit, miss, done := new_block(inout b), new_block(inout b), new_block(inout b)
		t := temp(inout b, e.type, span)
		branch(inout b, has_variant(inout c, inout b, u, e.index, span), hit, miss)
		b.at = hit
		payload := extend(inout b.body, u, Proj{kind = .Payload, index = e.index})
		assign_pair(inout b, place_of(t), e.type, copy_of(c, b, payload, span), const_bool(inout c, true, span), span)
		jump(inout b, done)
		b.at = miss
		assign(inout b, place_of(t), zero(inout c, e.type, span), span)
		jump(inout b, done)
		b.at = done
		assign(inout b, dest, copy_of(c, b, place_of(t), span), span)
	case .Unwrap:
		u := lower_place(inout c, inout b, e.a)
		hit, miss := new_block(inout b), new_block(inout b)
		branch(inout b, has_variant(inout c, inout b, u, e.index, span), hit, miss)
		b.at = miss
		panic_with(inout c, inout b, "unwrapped a nil value", span)
		b.at = hit
		payload := extend(inout b.body, u, Proj{kind = .Payload, index = e.index})
		assign(inout b, dest, copy_of(c, b, payload, span), span)
	case .Ternary:
		yes, no, done := new_block(inout b), new_block(inout b), new_block(inout b)
		t := temp(inout b, e.type, span)
		cond := lower_operand(inout c, inout b, e.b)
		entry := b.at
		branch(inout b, cond, yes, no)
		b.at = yes
		lower_arm_into(inout c, inout b, place_of(t), e.a, entry)
		jump(inout b, done)
		b.at = no
		lower_arm_into(inout c, inout b, place_of(t), e.c, entry)
		jump(inout b, done)
		b.at = done
		assign(inout b, dest, move_of(c, b, place_of(t), span), span)
	case .Or_Return: lower_or_return(inout c, inout b, dest, e)
	case .Or_Else:
		pair := temp(inout b, c.exprs[e.a].type, span)
		lower_into(inout c, inout b, place_of(pair), e.a)
		yes, no, done := new_block(inout b), new_block(inout b), new_block(inout b)
		t := temp(inout b, e.type, span)
		ok := extend(inout b.body, place_of(pair), Proj{kind = .Field, index = 1})
		entry := b.at
		branch(inout b, copy_of(c, b, ok, span), yes, no)
		b.at = yes
		value := extend(inout b.body, place_of(pair), Proj{kind = .Field, index = 0})
		assign(inout b, place_of(t), move_of(c, b, value, span), span)
		jump(inout b, done)
		b.at = no
		lower_arm_into(inout c, inout b, place_of(t), e.b, entry)
		jump(inout b, done)
		b.at = done
		assign(inout b, dest, move_of(c, b, place_of(t), span), span)
	}
}

// Leaves the procedure in the middle of a statement. The temporaries made for it so far are in its scopes,
// so that they are cleaned up like everything else; those not filled yet hold nothing to drop.
@(private)
lower_or_return :: proc(inout c: Checker, inout b: Builder, dest: Place, e: Expr) {
	t := temp(inout b, c.exprs[e.a].type, e.span)
	if !e.flag { lower_into(inout c, inout b, place_of(t), e.a) }
	b.locals[e.local] = t
	ok := lower_operand(inout c, inout b, e.b)
	yes, no := new_block(inout b), new_block(inout b)
	branch(inout b, ok, yes, no)
	b.at = no
	if e.flag { lower_into(inout c, inout b, place_of(t), e.a) }
	lower_list(inout c, inout b, e.list)
	b.at = yes
	if e.c != 0 { lower_into(inout c, inout b, dest, e.c) }
}

// The right side of `&&` or `||`, whose left one is in `t`: it only runs if that does not decide.
@(private)
lower_rest :: proc(inout c: Checker, inout b: Builder, op: Op, t: Local_Id, e: Expr_Id, span: Span) {
	more, done := new_block(inout b), new_block(inout b)
	so_far := copy_of(c, b, place_of(t), span)
	if op == .Cmp_And { branch(inout b, so_far, more, done) } else { branch(inout b, so_far, done, more) }
	b.at = more
	lower_scoped_into(inout c, inout b, place_of(t), e)
	jump(inout b, done)
	b.at = done
}

@(private)
is_big_zero :: proc(c: Checker, e: Expr_Id) -> bool { return c.exprs[e].kind == .Zero && !is_scalar(c, c.exprs[e].type) }

@(private)
assign_pair :: proc(inout b: Builder, dest: Place, t: Type_Id, x, y: Operand, span: Span) {
	assign_value(inout b, dest, Rvalue{kind = .Aggregate, type = t, ops = keep_operands(inout b.body, {x, y})}, span)
}

// For code that only runs on one path: its temporaries must be cleaned up on that path.
@(private)
lower_scoped_into :: proc(inout c: Checker, inout b: Builder, dest: Place, e: Expr_Id) {
	push_brief(inout b, c.exprs[e].span)
	// If the value cannot hold on to anything in here, not even slice literals are needed any longer.
	b.scopes[len(b.scopes)-1].brief = sema.has_borrow(c, c.exprs[e].type)
	lower_into(inout c, inout b, dest, e)
	pop_scope(inout c, inout b)
}

// One arm of a conditional that starts at the end of `entry`. If its value may borrow from its
// temporaries, they live as long as those around the conditional do.
@(private)
lower_arm_into :: proc(inout c: Checker, inout b: Builder, dest: Place, e: Expr_Id, entry: Block_Id) {
	if !sema.has_borrow(c, c.exprs[e].type) { lower_scoped_into(inout c, inout b, dest, e); return }
	push_brief(inout b, c.exprs[e].span)
	b.scopes[len(b.scopes)-1].fork, b.scopes[len(b.scopes)-1].entry = true, entry
	lower_into(inout c, inout b, dest, e)
	arm := pop(inout b.scopes)
	for item in arm.items {
		own(inout b, len(b.scopes)-1, item.local)
		start_empty(inout c, inout b, item.local, entry)
	}
}

// Gives a local that is set on one path only a zero value on all of them. That owns nothing, so it
// may be dropped wherever the paths have met.
@(private)
start_empty :: proc(inout c: Checker, inout b: Builder, l: Local_Id, entry: Block_Id) {
	type, span := b.body.locals[l].type, b.body.locals[l].span
	if !needs_drop(c, type) { return }
	append(inout b.body.blocks[entry].stmts, Stmt{kind = .Assign, place = place_of(l), value = Rvalue{kind = .Use, type = type, a = zero(inout c, type, span)}, span = span})
}

@(private)
variant_tag :: proc(c: Checker, t: Type_Id, index: int) -> int { return index if c.types.all[t].no_nil else index+1 }

@(private)
tag_of :: proc(c: Checker, inout b: Builder, u: Place, span: Span) -> Operand {
	t := temp(inout b, sema.T_I64, span)
	assign_value(inout b, place_of(t), Rvalue{kind = .Tag, type = sema.T_I64, place = u}, span)
	return copy_of(c, b, place_of(t), span)
}

@(private)
has_variant :: proc(inout c: Checker, inout b: Builder, u: Place, index: int, span: Span) -> Operand {
	tag := tag_of(c, inout b, u, span)
	want := variant_tag(c, place_type(c, b.body, u), index)
	value := const_int(inout c, want, sema.T_I64, span)
	return compare(c, inout b, .Cmp_Eq, tag, value, span)
}

@(private)
lower_nil_test :: proc(inout c: Checker, inout b: Builder, dest: Place, e: Expr) {
	x := e.a if c.exprs[e.b].kind == .Zero else e.b
	p := lower_place(inout c, inout b, x)
	n: Operand
	if type_kind(c, x) == .Union { n = tag_of(c, inout b, p, e.span) } else {
		t := temp(inout b, sema.T_I64, e.span)
		assign_value(inout b, place_of(t), Rvalue{kind = .Len, type = sema.T_I64, place = p}, e.span)
		n = copy_of(c, b, place_of(t), e.span)
	}
	assign_value(inout b, dest, Rvalue{kind = .Binary, type = sema.T_BOOL, op = e.op, a = n, b = const_int(inout c, 0, sema.T_I64, e.span)}, e.span)
}

@(private)
lower_aggregate :: proc(inout c: Checker, inout b: Builder, dest: Place, e: Expr) {
	count := int(e.list.count)
	#partial switch kind_of(c, e.type) {
	case .Slice:
		// The backing array belongs to the enclosing block, so a slice literal can be bound to a name.
		elem := c.types.all[e.type].elem
		array_type := sema.array_of(inout c, elem, count)
		array := new_local(inout b, Local{type = array_type, span = e.span})
		outer := len(b.scopes) - 1
		for outer > 0 && b.scopes[outer].brief {
			if b.scopes[outer].fork { start_empty(inout c, inout b, array, b.scopes[outer].entry) }
			outer -= 1
		}
		own(inout b, outer, array)
		lower_aggregate(inout c, inout b, place_of(array), Expr{kind = .Aggregate, type = array_type, span = e.span, list = e.list})
		assign_value(inout b, dest, Rvalue{kind = .Slice, type = e.type, place = place_of(array)}, e.span)
		return
	case .Dynamic:
		t := temp(inout b, e.type, e.span)
		none, capacity := const_int(inout c, 0, sema.T_INT, e.span), const_int(inout c, count, sema.T_INT, e.span)
		emit(inout b, Stmt{kind = .Builtin, builtin = .Make, place = place_of(t), has_place = true, args = keep_operands(inout b.body, {none, capacity}), span = e.span})
		for i in 0..<count {
			x := sema.link_at(c, e.list, i)
			span := c.exprs[x].span
			value := lower_operand(inout c, inout b, x)
			list := lend(inout c, inout b, place_of(t), true, span)
			emit(inout b, Stmt{kind = .Builtin, builtin = .Append, args = keep_operands(inout b.body, {list, value}), span = span})
		}
		assign(inout b, dest, move_of(c, b, place_of(t), e.span), e.span)
		return
	case .Map:
		t := temp(inout b, e.type, e.span)
		capacity := const_int(inout c, count, sema.T_INT, e.span)
		emit(inout b, Stmt{kind = .Builtin, builtin = .Make, place = place_of(t), has_place = true, args = keep_operands(inout b.body, {capacity}), span = e.span})
		for i in 0..<count {
			x := sema.link_at(c, e.list, i)
			span := c.exprs[x].span
			key := lower_operand(inout c, inout b, sema.link_at(c, e.keys, i))
			value := lower_operand(inout c, inout b, x)
			map_set(inout c, inout b, place_of(t), key, value, span)
		}
		assign(inout b, dest, move_of(c, b, place_of(t), e.span), e.span)
		return
	}
	ops := make([dynamic]Operand, count)
	for i in 0..<count {
		if sema.link_at(c, e.list, i) != 0 { continue }
		field := sema.field_of(c.types, e.type, i).type
		ops[i] = zero(inout c, field, e.span)
	}
	for k in 0..<(int(e.order.count) if e.order.count > 0 else count) {
		i := turn(c, e.order, k)
		if x := sema.link_at(c, e.list, i); x != 0 { ops[i] = lower_operand(inout c, inout b, x) }
	}
	assign_value(inout b, dest, Rvalue{kind = .Aggregate, type = e.type, ops = keep_operands(inout b.body, ops[:])}, e.span)
}

@(private)
map_set :: proc(inout c: Checker, inout b: Builder, m: Place, key, value: Operand, span: Span) {
	table := lend(inout c, inout b, m, true, span)
	emit(inout b, Stmt{kind = .Builtin, builtin = .Map_Set, args = keep_operands(inout b.body, {table, key, value}), span = span})
}

@(private)
keep_locals :: proc(inout body: Body, list: []Local_Id) -> List {
	first := u32(len(body.kept))
	for x in list { append(inout body.kept, x) }
	return List{first, u32(len(list))}
}

// What is evaluated in the place `k` of an `Expr.order`.
@(private)
turn :: proc(c: Checker, order: List, k: int) -> int { return k if order.count == 0 else c.numbers[int(order.first)+k] }

// Arguments are evaluated left to right as they are written, except that `inout` borrows start last. That
// keeps `append(inout xs, len(xs))` valid without weakening any overlap check.
@(private)
lower_args :: proc(inout c: Checker, inout b: Builder, args, order: List, callee: Type_Id) -> (list, kept: List) {
	count := int(args.count)
	ops := make([dynamic]Operand, count)
	slices := make([dynamic]Rvalue, count)
	keep: [dynamic]Local_Id
	for k in 0..<count {
		i := turn(c, order, k)
		arg := sema.arg_at(c, args, i)
		mode := sema.param_of(c.types, callee, i).mode
		if mode != .Inout { ops[i] = lower_argument(inout c, inout b, arg, mode, inout keep) } else if cuts(c, arg.expr) {
			e := c.exprs[arg.expr]
			slices[i] = prepare_slice(inout c, inout b, e)
		} else { prepare(inout c, inout b, arg.expr) }
	}
	for k in 0..<count {
		i := turn(c, order, k)
		if sema.param_of(c.types, callee, i).mode != .Inout { continue }
		arg := sema.arg_at(c, args, i)
		p: Place
		if cuts(c, arg.expr) {
			e := c.exprs[arg.expr]
			t := temp(inout b, e.type, e.span)
			cut(inout c, inout b, place_of(t), e, slices[i])
			p = place_of(t)
		} else {
			b.lending = arg.span
			p = place(inout c, inout b, arg.expr, .Panic)
			b.lending = Span{}
		}
		ops[i] = lend(inout c, inout b, p, true, arg.span)
	}
	return keep_operands(inout b.body, ops[:]), keep_locals(inout b.body, keep[:])
}

// `inout xs[a:b]` lends the elements; the slice itself is made for the call.
@(private)
cuts :: proc(c: Checker, e: Expr_Id) -> bool { return c.exprs[e].kind == .Slice && type_kind(c, e) == .Slice }

@(private)
lower_argument :: proc(inout c: Checker, inout b: Builder, arg: sema.Arg, mode: Mode, inout keep: [dynamic]Local_Id) -> Operand {
	if mode == .Sink { return lower_operand(inout c, inout b, arg.expr) }
	e := c.exprs[arg.expr]
	if is_scalar(c, e.type) {
		if arg.mode != .In || !sema.is_place(c, e) || sema.is_exclusive_slice(c, e) { return lower_operand(inout c, inout b, arg.expr) }
		// Scalars travel by value, but a borrow written as `in x` still excludes `inout x` in the same call.
		p := lower_place(inout c, inout b, arg.expr)
		t := temp(inout b, e.type, e.span)
		assign(inout b, place_of(t), copy_of(c, b, p, e.span), e.span)
		append(inout keep, borrow(inout c, inout b, p, false, arg.span))
		return copy_of(c, b, place_of(t), e.span)
	}
	p := lower_place(inout c, inout b, arg.expr)
	id := borrow(inout c, inout b, p, false, arg.span if arg.span.file != "" else e.span)
	return copy_of(c, b, place_of(id), e.span)
}

@(private)
lower_call :: proc(inout c: Checker, inout b: Builder, dest: Place, has_dest: bool, e: Expr) {
	callee := lower_operand(inout c, inout b, e.a)
	args, keep := lower_args(inout c, inout b, e.args, e.order, c.exprs[e.a].type)
	emit(inout b, Stmt{kind = .Call, place = dest, has_place = has_dest && kind_of(c, e.type) != .Void, callee = callee, args = args, keep = keep, span = e.span})
}

@(private)
lower_builtin :: proc(inout c: Checker, inout b: Builder, dest: Place, has_dest: bool, id: Expr_Id) {
	e := c.exprs[id]
	span, count := e.span, int(e.args.count)
	s := Stmt{kind = .Builtin, builtin = e.builtin, place = dest, has_place = has_dest, span = span, expr = id}
	ops := make([dynamic]Operand, count)
	keep: [dynamic]Local_Id
	#partial switch e.builtin {
	case .Len, .Cap:
		p := lower_place(inout c, inout b, sema.arg_at(c, e.args, 0).expr)
		assign_value(inout b, dest, Rvalue{kind = .Len if e.builtin == .Len else .Cap, type = e.type, place = p}, span)
		return
	case .Append, .Pop, .Clear, .Delete_Key, .Print_To:
		// The first one is borrowed as `inout`, and last.
		first := sema.arg_at(c, e.args, 0)
		prepare(inout c, inout b, first.expr)
		for i in 1..<count {
			arg := sema.arg_at(c, e.args, i)
			if e.builtin == .Delete_Key || e.builtin == .Print_To { ops[i] = lower_argument(inout c, inout b, arg, .In, inout keep) } else { ops[i] = lower_operand(inout c, inout b, arg.expr) }
		}
		p := place(inout c, inout b, first.expr, .Panic)
		ops[0] = lend(inout c, inout b, p, true, first.span)
	case .Join:
		// Joining is what dropping a thread handle does.
		thread := sema.arg_at(c, e.args, 0).expr
		t := temp(inout b, c.exprs[thread].type, span)
		lower_into(inout c, inout b, place_of(t), thread)
		return
	case .Spawn, .Delete, .Free, .Make, .New, .Panic, .Exit, .Min, .Max, .Clamp, .Abs:
		for i in 0..<count { ops[i] = lower_operand(inout c, inout b, sema.arg_at(c, e.args, i).expr) }
	case .Assert:
		ok, failed := new_block(inout b), new_block(inout b)
		branch(inout b, lower_operand(inout c, inout b, sema.arg_at(c, e.args, 0).expr), ok, failed)
		b.at = failed
		push_brief(inout b, span)
		message := lower_operand(inout c, inout b, sema.arg_at(c, e.args, 1).expr)
		s.args = keep_operands(inout b.body, {message})
		emit(inout b, s)
		terminate(inout b, Terminator{kind = .Unreachable, span = span})
		pop(inout b.scopes)
		b.at = ok
		return
	case: // reads only
		for i in 0..<count { ops[i] = lower_argument(inout c, inout b, sema.arg_at(c, e.args, i), .In, inout keep) }
	}
	s.args = keep_operands(inout b.body, ops[:])
	s.keep = keep_locals(inout b.body, keep[:])
	emit(inout b, s)
	if e.builtin == .Panic || e.builtin == .Exit {
		terminate(inout b, Terminator{kind = .Unreachable, span = span})
		b.at = new_block(inout b)
	}
}

// Statements.

@(private)
lower_list :: proc(inout c: Checker, inout b: Builder, list: List) {
	for i in 0..<int(list.count) { lower_stmt(inout c, inout b, sema.stmt_at(c, list, i)) }
}

// Goes on to `to` if that is not 0, and closes as many scopes `around` the block as well.
@(private)
lower_block :: proc(inout c: Checker, inout b: Builder, list: List, end: Span, to := Block_Id(0), around := 0) {
	push_scope(inout b, end)
	lower_list(inout c, inout b, list)
	close_scopes(inout c, inout b, 1+around, to)
}

@(private)
condition :: proc(inout c: Checker, inout b: Builder, e: Expr_Id) -> Operand {
	span := c.exprs[e].span
	t := new_local(inout b, Local{type = sema.T_BOOL, span = span})
	lower_scoped_into(inout c, inout b, place_of(t), e)
	return copy_of(c, b, place_of(t), span)
}

@(private)
statement_end :: proc(s: sema.Stmt) -> Span { return Span{s.span.file, max(s.span.start, s.span.end-1), s.span.end} }

@(private)
lower_stmt :: proc(inout c: Checker, inout b: Builder, s: sema.Stmt) {
	switch s.kind {
	case .Expr:
		push_brief(inout b, statement_end(s))
		x := c.exprs[s.x]
		if kind_of(c, x.type) == .Void {
			#partial switch x.kind {
			case .Call:      lower_call(inout c, inout b, Place{}, false, x)
			case .Or_Return: lower_or_return(inout c, inout b, Place{}, x)
			case:            lower_builtin(inout c, inout b, Place{}, false, s.x)
			}
		} else {
			t := temp(inout b, x.type, x.span)
			lower_into(inout c, inout b, place_of(t), s.x)
		}
		pop_scope(inout c, inout b)
	case .Let:
		push_brief(inout b, statement_end(s))
		l := c.locals[s.local]
		id := new_local(inout b, Local{name = l.name, type = l.type, span = l.span})
		lower_into(inout c, inout b, place_of(id), s.x)
		pop_scope(inout c, inout b)
		b.locals[s.local] = id
		own(inout b, len(b.scopes)-1, id)
	case .Assign:    lower_assign(inout c, inout b, s)
	case .Op_Assign: lower_op_assign(inout c, inout b, s)
	case .Block:
		done := new_block(inout b)
		b.targets[s.node] = Target{break_to = done, depth = len(b.scopes)}
		lower_block(inout c, inout b, s.body, s.end, done)
		b.at = done
	case .If:
		push_scope(inout b, s.end)
		lower_list(inout c, inout b, s.init)
		yes, no, done := new_block(inout b), new_block(inout b), new_block(inout b)
		b.targets[s.node] = Target{break_to = done, depth = len(b.scopes)}
		branch(inout b, condition(inout c, inout b, s.x), yes, no)
		b.at = yes
		lower_block(inout c, inout b, s.body, s.end, done)
		b.at = no
		lower_block(inout c, inout b, s.els, statement_end(s), done)
		b.at = done
		pop_scope(inout c, inout b)
	case .For:
		push_scope(inout b, s.end)
		lower_list(inout c, inout b, s.init)
		head, body, next, done := new_block(inout b), new_block(inout b), new_block(inout b), new_block(inout b)
		b.targets[s.node] = Target{done, next, len(b.scopes)}
		jump(inout b, head)
		b.at = head
		if s.x != 0 && !(c.exprs[s.x].kind == .Const_Bool && c.exprs[s.x].flag) { branch(inout b, condition(inout c, inout b, s.x), body, done) } else { jump(inout b, body) }
		b.at = body
		lower_block(inout c, inout b, s.body, s.end, next)
		b.at = next
		lower_list(inout c, inout b, s.post)
		jump(inout b, head)
		b.at = done
		pop_scope(inout c, inout b)
	case .For_Range:   lower_range(inout c, inout b, s)
	case .For_Each:    lower_each(inout c, inout b, s)
	case .For_Map:     lower_each_entry(inout c, inout b, s)
	case .Switch:      lower_switch(inout c, inout b, s)
	case .Type_Switch: lower_type_switch(inout c, inout b, s)
	case .Return:      lower_return(inout c, inout b, s)
	case .Break, .Continue:
		t := b.targets[s.target]
		leave(inout c, inout b, t.depth, to = t.break_to if s.kind == .Break else t.continue_to)
		b.at = new_block(inout b)
	case .Defer:
		b.defers += 1
		append(inout b.scopes[len(b.scopes)-1].items, Scope_Item{is_defer = true, deferred = s.body, end = s.end, number = b.defers})
	}
}

@(private)
lower_assign :: proc(inout c: Checker, inout b: Builder, s: sema.Stmt) {
	push_brief(inout b, statement_end(s))
	// Every target is located before anything is stored, so no store can redirect another.
	for i in 0..<int(s.lhs.count) {
		l := sema.link_at(c, s.lhs, i)
		if l != 0 { prepare_target(inout c, inout b, l) }
	}
	lower_list(inout c, inout b, s.init)
	values := make([dynamic]Operand, int(s.rhs.count))
	for i in 0..<int(s.rhs.count) { values[i] = lower_operand(inout c, inout b, sema.link_at(c, s.rhs, i)) }
	for i in 0..<int(s.lhs.count) {
		id := sema.link_at(c, s.lhs, i)
		if id == 0 { continue }
		l := c.exprs[id]
		if l.kind == .Index && type_kind(c, l.a) == .Map {
			m := place(inout c, inout b, l.a, .Panic)
			key := move_of(c, b, place_of(held(b, id)), c.exprs[l.b].span)
			map_set(inout c, inout b, m, key, values[i], s.span)
			continue
		}
		p := place(inout c, inout b, id, .Panic)
		if needs_drop(c, l.type) { emit(inout b, Stmt{kind = .Drop, place = p, span = l.span, overwrites = true}) }
		assign(inout b, p, values[i], s.span)
	}
	pop_scope(inout c, inout b)
}

@(private)
lower_op_assign :: proc(inout c: Checker, inout b: Builder, s: sema.Stmt) {
	push_brief(inout b, statement_end(s))
	prepare_target(inout c, inout b, s.x)
	type, x_span, y_span := c.exprs[s.x].type, c.exprs[s.x].span, c.exprs[s.y].span
	if s.op == .Cmp_And || s.op == .Cmp_Or {
		value := temp(inout b, type, y_span)
		old := place(inout c, inout b, s.x)
		assign(inout b, place_of(value), copy_of(c, b, old, x_span), x_span)
		more, done := new_block(inout b), new_block(inout b)
		so_far := copy_of(c, b, place_of(value), x_span)
		if s.op == .Cmp_And { branch(inout b, so_far, more, done) } else { branch(inout b, so_far, done, more) }
		b.at = more
		lower_scoped_into(inout c, inout b, place_of(value), s.y)
		p := place(inout c, inout b, s.x, .Insert)
		assign(inout b, p, copy_of(c, b, place_of(value), y_span), s.span)
		jump(inout b, done)
		b.at = done
	} else {
		y := lower_operand(inout c, inout b, s.y)
		p := place(inout c, inout b, s.x, .Insert)
		t := temp(inout b, type, x_span)
		assign_value(inout b, place_of(t), Rvalue{kind = .Binary, type = type, op = s.op, a = copy_of(c, b, p, x_span), b = y}, s.span)
		assign(inout b, p, copy_of(c, b, place_of(t), s.span), s.span)
	}
	pop_scope(inout c, inout b)
}

@(private)
lower_return :: proc(inout c: Checker, inout b: Builder, s: sema.Stmt) {
	push_brief(inout b, statement_end(s))
	result := b.body.locals[RETURN].type
	results, given := c.insts[b.body.inst].results, int(s.rhs.count)
	if count := int(results.count); count > 0 {
		// What is returned goes to the named results first, where deferred statements see it.
		values := make([dynamic]Operand, count)
		bare := s.x == 0
		for i in 0..<given {
			r := c.exprs[sema.link_at(c, s.rhs, i)]
			bare &&= r.kind == .Local && r.local == variable_at(c, results, i)
		}
		if s.x != 0 {
			t := temp(inout b, c.exprs[s.x].type, c.exprs[s.x].span)
			lower_into(inout c, inout b, place_of(t), s.x)
			for i in 0..<count {
				p := extend(inout b.body, place_of(t), Proj{kind = .Field, index = i})
				values[i] = move_of(c, b, p, s.span)
			}
		} else if !bare {
			for i in 0..<given { values[i] = lower_operand(inout c, inout b, sema.link_at(c, s.rhs, i)) }
		}
		if !bare {
			for i in 0..<count {
				r := variable_at(c, results, i)
				p := place_of(b.locals[r])
				if needs_drop(c, c.locals[r].type) { emit(inout b, Stmt{kind = .Drop, place = p, span = s.span, overwrites = true}) }
				assign(inout b, p, values[i], s.span)
			}
		}
		pop_scope(inout c, inout b)
		finish_return(inout c, inout b, s.span)
		b.at = new_block(inout b)
		return
	}
	if s.x != 0 {
		lower_into(inout c, inout b, place_of(RETURN), s.x)
	} else if given == 1 {
		lower_into(inout c, inout b, place_of(RETURN), sema.link_at(c, s.rhs, 0))
	} else if given > 1 {
		ops := make([dynamic]Operand, given)
		for i in 0..<given { ops[i] = lower_operand(inout c, inout b, sema.link_at(c, s.rhs, i)) }
		assign_value(inout b, place_of(RETURN), Rvalue{kind = .Aggregate, type = result, ops = keep_operands(inout b.body, ops[:])}, s.span)
	}
	pop_scope(inout c, inout b)
	finish_return(inout c, inout b, s.span)
	b.at = new_block(inout b)
}

// Leaves the procedure, with the results where they belong by now.
@(private)
finish_return :: proc(inout c: Checker, inout b: Builder, span: Span) {
	if b.apart || !has_deferred(b, 1) {
		leave(inout c, inout b, 1)
		return_results(inout c, inout b, span)
		return
	}
	if b.exit == 0 {
		from := b.at
		b.exit = new_block(inout b)
		append(inout b.body.regions, Region{first = b.exit, end = b.exit+1})
		b.at = b.exit
		return_results(inout c, inout b, span)
		b.at = from
	}
	leave(inout c, inout b, 1, to = b.exit, span = span)
}

// When all that was deferred has run, the named results are what is returned. Only they and the parameters are left.
@(private)
return_results :: proc(inout c: Checker, inout b: Builder, span: Span) {
	results := c.insts[b.body.inst].results
	if count := int(results.count); count > 0 {
		values := make([dynamic]Operand, count)
		for i in 0..<count { values[i] = move_of(c, b, place_of(b.locals[variable_at(c, results, i)]), span) }
		if count == 1 { assign(inout b, place_of(RETURN), values[0], span) } else {
			assign_value(inout b, place_of(RETURN), Rvalue{kind = .Aggregate, type = b.body.locals[RETURN].type, ops = keep_operands(inout b.body, values[:])}, span)
		}
	}
	leave(inout c, inout b, 0, 1)
	terminate(inout b, Terminator{kind = .Return, span = span})
}

// Loops.

@(private)
step :: proc(inout c: Checker, inout b: Builder, l: Local_Id, span: Span) {
	t := b.body.locals[l].type
	assign_value(inout b, place_of(l), Rvalue{kind = .Binary, op = .Add, type = t, a = copy_of(c, b, place_of(l), span), b = const_int(inout c, 1, t, span)}, span)
}

@(private)
bind_loop_value :: proc(inout c: Checker, inout b: Builder, l: sema.Local_Id, op: Operand) {
	id := declare(inout c, inout b, l)
	assign(inout b, place_of(id), op, c.locals[l].span)
	own(inout b, len(b.scopes)-1, id)
}

// Makes `l` stand for `p`: a copy of what is there, or a borrow of it.
@(private)
bind_part :: proc(inout c: Checker, inout b: Builder, l: sema.Local_Id, p: Place, span: Span) {
	if c.locals[l].ref == .None { bind_loop_value(inout c, inout b, l, copy_of(c, b, p, span)); return }
	id := declare(inout c, inout b, l)
	assign_value(inout b, place_of(id), Rvalue{kind = .Ref, type = b.body.locals[id].type, place = p, mut = c.locals[l].ref == .Mut}, span)
	own(inout b, len(b.scopes)-1, id)
}

@(private)
lower_range :: proc(inout c: Checker, inout b: Builder, s: sema.Stmt) {
	push_scope(inout b, s.end)
	lower_list(inout c, inout b, s.init)
	t, x_span, y_span := c.exprs[s.x].type, c.exprs[s.x].span, c.exprs[s.y].span
	counter, last := temp(inout b, t, x_span), temp(inout b, t, y_span)
	lower_scoped_into(inout c, inout b, place_of(counter), s.x)
	index := temp(inout b, sema.T_INT, s.span)
	if s.index != 0 { assign(inout b, place_of(index), const_int(inout c, 0, sema.T_INT, s.span), s.span) }
	head, body, next, done := new_block(inout b), new_block(inout b), new_block(inout b), new_block(inout b)
	b.targets[s.node] = Target{done, next, len(b.scopes)}
	jump(inout b, head)
	b.at = head
	lower_scoped_into(inout c, inout b, place_of(last), s.y) // before every step, for the body may change it
	now, limit := copy_of(c, b, place_of(counter), x_span), copy_of(c, b, place_of(last), y_span)
	cond := new_local(inout b, Local{type = sema.T_BOOL, span = s.span})
	assign_value(inout b, place_of(cond), Rvalue{kind = .Binary, op = .Lt_Eq if s.inclusive else .Lt, type = sema.T_BOOL, a = now, b = limit}, s.span)
	branch(inout b, copy_of(c, b, place_of(cond), s.span), body, done)
	b.at = body
	push_scope(inout b, s.end)
	bind_loop_value(inout c, inout b, s.local, copy_of(c, b, place_of(counter), s.span))
	if s.index != 0 { bind_loop_value(inout c, inout b, s.index, copy_of(c, b, place_of(index), s.span)) }
	lower_block(inout c, inout b, s.body, s.end, next, 1)
	b.at = next
	if s.inclusive {
		// Stop before stepping past the last value: it may be the largest one its type can hold.
		more := new_block(inout b)
		assign_value(inout b, place_of(cond), Rvalue{kind = .Binary, op = .Lt, type = sema.T_BOOL, a = now, b = limit}, s.span)
		branch(inout b, copy_of(c, b, place_of(cond), s.span), more, done)
		b.at = more
	}
	step(inout c, inout b, counter, s.span)
	if s.index != 0 { step(inout c, inout b, index, s.span) }
	jump(inout b, head)
	b.at = done
	pop_scope(inout c, inout b)
}

@(private)
lower_each :: proc(inout c: Checker, inout b: Builder, s: sema.Stmt) {
	push_scope(inout b, s.end)
	lower_list(inout c, inout b, s.init)
	mut := c.locals[s.local].ref == .Mut
	span := c.exprs[s.x].span
	type := c.types.all[c.exprs[s.x].type]
	seq := lower_place(inout c, inout b, s.x, .Panic if mut else .Zero)
	// Borrow the sequence for the whole loop: it can neither change length nor move under it.
	if mut || type.kind == .Array {
		id := borrow(inout c, inout b, seq, mut, span)
		seq = extend(inout b.body, place_of(id), Proj{kind = .Deref})
	} else {
		slice := sema.slice_of(inout c, type.elem)
		t := temp(inout b, slice, span)
		assign_value(inout b, place_of(t), Rvalue{kind = .Slice, type = slice, place = seq}, span)
		seq = place_of(t)
	}
	index := temp(inout b, sema.T_INT, s.span)
	assign(inout b, place_of(index), const_int(inout c, 0, sema.T_INT, s.span), s.span)
	head, body, next, done := new_block(inout b), new_block(inout b), new_block(inout b), new_block(inout b)
	b.targets[s.node] = Target{done, next, len(b.scopes)}
	jump(inout b, head)
	b.at = head
	n: Operand
	if type.kind == .Array { n = const_int(inout c, type.count, sema.T_INT, s.span) } else {
		count := new_local(inout b, Local{type = sema.T_INT, span = s.span})
		assign_value(inout b, place_of(count), Rvalue{kind = .Len, type = sema.T_INT, place = seq}, span)
		n = copy_of(c, b, place_of(count), s.span)
	}
	cond := new_local(inout b, Local{type = sema.T_BOOL, span = s.span})
	assign_value(inout b, place_of(cond), Rvalue{kind = .Binary, op = .Lt, type = sema.T_BOOL, a = copy_of(c, b, place_of(index), s.span), b = n}, s.span)
	branch(inout b, copy_of(c, b, place_of(cond), s.span), body, done)
	b.at = body
	push_scope(inout b, s.end)
	elem := extend(inout b.body, seq, Proj{kind = .Index, local = index})
	bind_part(inout c, inout b, s.local, elem, span)
	if s.index != 0 { bind_loop_value(inout c, inout b, s.index, copy_of(c, b, place_of(index), s.span)) }
	lower_block(inout c, inout b, s.body, s.end, next, 1)
	b.at = next
	step(inout c, inout b, index, s.span)
	jump(inout b, head)
	b.at = done
	pop_scope(inout c, inout b)
}

// Entries come in the order they were put in.
@(private)
lower_each_entry :: proc(inout c: Checker, inout b: Builder, s: sema.Stmt) {
	push_scope(inout b, s.end)
	lower_list(inout c, inout b, s.init)
	mut := s.index != 0 && c.locals[s.index].ref == .Mut
	span := c.exprs[s.x].span
	table := lower_place(inout c, inout b, s.x, .Panic if mut else .Zero)
	lent := borrow(inout c, inout b, table, mut, span)
	m := extend(inout b.body, place_of(lent), Proj{kind = .Deref})
	at := temp(inout b, sema.T_INT, s.span)
	assign(inout b, place_of(at), const_int(inout c, 0, sema.T_INT, s.span), s.span)
	head, body, next, done := new_block(inout b), new_block(inout b), new_block(inout b), new_block(inout b)
	b.targets[s.node] = Target{done, next, len(b.scopes)}
	jump(inout b, head)
	b.at = head
	assign_value(inout b, place_of(at), Rvalue{kind = .Next, type = sema.T_INT, place = m, a = copy_of(c, b, place_of(at), s.span)}, span)
	cond := new_local(inout b, Local{type = sema.T_BOOL, span = s.span})
	assign_value(inout b, place_of(cond), Rvalue{kind = .Binary, op = .Gt_Eq, type = sema.T_BOOL, a = copy_of(c, b, place_of(at), s.span), b = const_int(inout c, 0, sema.T_INT, s.span)}, s.span)
	branch(inout b, copy_of(c, b, place_of(cond), s.span), body, done)
	b.at = body
	push_scope(inout b, s.end)
	key := extend(inout b.body, m, Proj{kind = .Key, local = at})
	bind_part(inout c, inout b, s.local, key, span)
	if s.index != 0 {
		value := extend(inout b.body, m, Proj{kind = .Value, local = at})
		bind_part(inout c, inout b, s.index, value, span)
	}
	lower_block(inout c, inout b, s.body, s.end, next, 1)
	b.at = next
	step(inout c, inout b, at, s.span)
	jump(inout b, head)
	b.at = done
	pop_scope(inout c, inout b)
}

// Switches.

@(private)
case_at :: proc(c: Checker, s: sema.Stmt, i: int) -> sema.Case { return c.cases[int(s.cases.first)+i] }

// Goes to `yes` or `no`, by how `x` compares to the case's value `e`.
@(private)
test_case :: proc(inout c: Checker, inout b: Builder, op: Op, x: Local_Id, e: Expr_Id, yes, no: Block_Id) {
	span := c.exprs[e].span
	t := new_local(inout b, Local{type = sema.T_BOOL, span = span})
	push_brief(inout b, span)
	y := lower_operand(inout c, inout b, e)
	assign_value(inout b, place_of(t), Rvalue{kind = .Binary, op = op, type = sema.T_BOOL, a = copy_of(c, b, place_of(x), span), b = y}, span)
	pop_scope(inout c, inout b)
	branch(inout b, copy_of(c, b, place_of(t), span), yes, no)
}

@(private)
lower_switch :: proc(inout c: Checker, inout b: Builder, s: sema.Stmt) {
	push_scope(inout b, s.end)
	lower_list(inout c, inout b, s.init)
	type, span := c.exprs[s.x].type, c.exprs[s.x].span
	x := temp(inout b, type, span)
	// Text that is looked at lives as long as the switch.
	if sema.has_borrow(c, type) { lower_into(inout c, inout b, place_of(x), s.x) } else { lower_scoped_into(inout c, inout b, place_of(x), s.x) }
	done := new_block(inout b)
	b.targets[s.node] = Target{break_to = done, depth = len(b.scopes)}
	count := int(s.cases.count)
	bodies := make([dynamic]Block_Id, count)
	default := -1
	for i in 0..<count {
		bodies[i] = new_block(inout b)
		if case_at(c, s, i).is_default { default = i }
	}
	for i in 0..<count {
		values := case_at(c, s, i).values
		for j in 0..<int(values.count) {
			v := c.case_values[int(values.first)+j]
			next := new_block(inout b)
			if v.hi == 0 { test_case(inout c, inout b, .Cmp_Eq, x, v.lo, bodies[i], next) } else {
				upper := new_block(inout b)
				test_case(inout c, inout b, .Gt_Eq, x, v.lo, upper, next)
				b.at = upper
				test_case(inout c, inout b, .Lt_Eq if v.inclusive else .Lt, x, v.hi, bodies[i], next)
			}
			b.at = next
		}
	}
	if default >= 0 { jump(inout b, bodies[default]) } else if s.exhaustive { panic_with(inout c, inout b, "enum holds a value outside of its members", span) } else { jump(inout b, done) }
	for i in 0..<count {
		b.at = bodies[i]
		lower_block(inout c, inout b, case_at(c, s, i).body, s.end, done)
	}
	b.at = done
	pop_scope(inout c, inout b)
}

@(private)
lower_type_switch :: proc(inout c: Checker, inout b: Builder, s: sema.Stmt) {
	push_scope(inout b, s.end)
	count := int(s.cases.count)
	changes := false
	for i in 0..<count {
		l := case_at(c, s, i).binding
		if l != 0 && c.locals[l].ref == .Mut { changes = true }
	}
	type, span := c.exprs[s.x].type, c.exprs[s.x].span
	u := lower_place(inout c, inout b, s.x, .Panic if changes else .Zero)
	tag := tag_of(c, inout b, u, span)
	done := new_block(inout b)
	b.targets[s.node] = Target{break_to = done, depth = len(b.scopes)}
	values := List{first = u32(len(b.body.values))}
	targets: [dynamic]Block_Id
	default := done
	bodies := make([dynamic]Block_Id, count)
	for i in 0..<count {
		k := case_at(c, s, i)
		bodies[i] = new_block(inout b)
		if k.is_default { default = bodies[i] }
		for j in 0..<int(k.variants.count) {
			v := c.numbers[int(k.variants.first)+j]
			append(inout b.body.values, sema.wide(variant_tag(c, type, v) if v >= 0 else 0))
			values.count += 1
			append(inout targets, bodies[i])
		}
	}
	if s.exhaustive { default = new_block(inout b) }
	append(inout targets, default)
	terminate(inout b, Terminator{kind = .Switch, cond = tag, values = values, targets = keep_targets(inout b.body, targets[:]), span = span})
	if s.exhaustive {
		b.at = default
		panic_with(inout c, inout b, "union holds none of its variants", span)
	}
	for i in 0..<count {
		k := case_at(c, s, i)
		b.at = bodies[i]
		push_scope(inout b, s.end)
		if k.binding != 0 {
			p := u
			if k.variants.count == 1 && c.numbers[k.variants.first] >= 0 { p = extend(inout b.body, u, Proj{kind = .Payload, index = c.numbers[k.variants.first]}) }
			bind_part(inout c, inout b, k.binding, p, span)
		}
		lower_block(inout c, inout b, k.body, s.end, done, 1)
	}
	b.at = done
	pop_scope(inout c, inout b)
}
