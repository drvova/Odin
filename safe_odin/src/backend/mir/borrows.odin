package mir

import "std:fmt"
import "sema"

// Non-lexical borrow checking. A loan is one borrow expression. Every local that can hold borrows
// carries the set of loans its value may stem from, and a loan is live while such a local is.
//
// The set has two halves. The near one has the loans of what the pointers in the value itself refer
// to, the far one those of anything behind these. A slice that is copied out from behind a reference
// was borrowed from its own owner, so it takes along the far half only.
//
// A struct has a slot for each of its fields that can hold borrows, everything else has a single one.
@(private)
Loan :: struct {
	place:  Place,
	mut:    bool,
	span:   Span,
	sliced: bool, // of some elements of `place`, and of nothing that is stored next to them
	cut:    Cut,
}

// Where a slice expression starts and ends, as far as that is known without running the program.
@(private)
Cut :: struct { low, high: Bound }

@(private)
Bound_Kind :: enum { Unknown, Number, Local }

@(private)
Bound :: struct {
	kind:  Bound_Kind,
	value: int, // the number, or the local that has it and never changes
}

// The slots of a place. There is none if nothing in it can hold a borrow.
@(private)
Slots :: struct {
	first, count: int,
	exact:        bool, // the place is all that is in them; otherwise it is a part of the only one, or lies behind it
}

@(private)
Borrows :: struct {
	loans:     [dynamic]Loan,
	loan_at:   map[[2]int]int,        // of the statement at (block, index)
	loans_of:  [dynamic][dynamic]int, // of places in each local
	of:        [dynamic]Slots,        // of each local
	slots:     int,
	types:     [dynamic]Type_Id, // of what each slot stands for
	fixed:     [dynamic]Bound,   // for each local: what it always holds, once it holds anything
	live_in:   [dynamic]Bits,
	lent:      Bits, // the slots of locals that are borrowed themselves, so that they can change unseen
	order:     [dynamic]Block_Id,
	reachable: [dynamic]bool,
	reported:  [dynamic]bool,
}

// How many pointers lie between a local and the place `p` in it.
@(private)
crossings :: proc(c: Checker, body: Body, p: Place) -> int {
	count := 0
	t := root_type(c, body, p)
	for i in 0..<int(p.proj.count) {
		q := proj_at(body, p, i)
		if q.kind == .Deref || q.kind == .Index && kind_of(c, t) != .Array && kind_of(c, t) != .Dynamic { count += 1 }
		t = project_type(c, t, q)
	}
	return count
}

// Structs with more parts than this are not taken apart.
@(private)
MAX_PARTS :: 16

// How many slots a value of type `t` takes, or `MAX_PARTS+1` if a struct is too large to be taken apart.
@(private)
parts :: proc(c: Checker, t: Type_Id) -> int {
	kind := kind_of(c, t)
	if kind == .Ref { return 1 }
	if !has_borrow(c, t) { return 0 }
	if kind != .Struct && kind != .Tuple { return 1 }
	fields := c.types.all[t].fields
	total := 0
	for i in 0..<int(fields.count) {
		total += parts(c, c.types.fields[int(fields.first)+i].type)
		if total > MAX_PARTS { return MAX_PARTS + 1 }
	}
	return total
}

@(private)
width :: proc(c: Checker, t: Type_Id) -> int {
	n := parts(c, t)
	return n if n <= MAX_PARTS else 1
}

@(private)
is_split :: proc(c: Checker, t: Type_Id) -> bool {
	kind := kind_of(c, t)
	return (kind == .Struct || kind == .Tuple) && parts(c, t) <= MAX_PARTS
}

@(private)
add_slots :: proc(c: Checker, inout b: Borrows, t: Type_Id) {
	if width(c, t) == 0 { return }
	if !is_split(c, t) {
		append(inout b.types, t)
		b.slots += 1
		return
	}
	fields := c.types.all[t].fields
	for i in 0..<int(fields.count) { add_slots(c, inout b, c.types.fields[int(fields.first)+i].type) }
}

@(private)
slots_of :: proc(c: Checker, b: Borrows, body: Body, p: Place) -> Slots {
	if p.local == GLOBAL { return Slots{} }
	s := b.of[p.local]
	t := body.locals[p.local].type
	for i in 0..<int(p.proj.count) {
		if s.count == 0 { return Slots{} }
		q := proj_at(body, p, i)
		if q.kind != .Field || !is_split(c, t) { return Slots{s.first, s.count, false} }
		fields := c.types.all[t].fields
		for j in 0..<q.index { s.first += width(c, c.types.fields[int(fields.first)+j].type) }
		t = c.types.fields[int(fields.first)+q.index].type
		s.count = width(c, t)
	}
	return s if s.count > 0 else Slots{}
}

@(private)
any_holds :: proc(sets: Sets, state: Held, s: Slots, loan: int) -> bool {
	for i in s.first..<s.first+s.count { if holds(sets, held_by(state, i), loan) { return true } }
	return false
}

// The first loan from number `from` on that one of the slots holds, or -1.
@(private)
next_loan :: proc(sets: Sets, state: Held, s: Slots, from: int) -> int {
	first := sets.n
	for i in s.first..<s.first+s.count {
		set := held_by(state, i)
		if set == 0 { continue }
		members := sets.all[set][:]
		near, far := lower_bound(members, from), lower_bound(members, sets.n+from)
		if near < len(members) && members[near] < sets.n { first = min(first, members[near]) }
		if far < len(members) { first = min(first, members[far]-sets.n) }
	}
	return first if first < sets.n else -1
}

@(private)
set_all :: proc(inout live: Bits, s: Slots) { for i in s.first..<s.first+s.count { set(inout live, i) } }

// Makes slots live or not, and notes those that change.
@(private)
turn_all :: proc(inout live: Bits, s: Slots, on: bool, inout flips: [dynamic]int) {
	for i in s.first..<s.first+s.count {
		if has(live, i) == on { continue }
		if on { set(inout live, i) } else { unset(inout live, i) }
		append(inout flips, i)
	}
}

// What the locals hold that are only ever given one value: a constant, or the value of another one
// that cannot change either. In a loop a local is given many.
@(private)
find_fixed :: proc(c: Checker, inout b: Borrows, body: Body) {
	Origin :: struct { writes: int, block: Block_Id, from: Operand, copied: bool }
	origins := make([dynamic]Origin, len(body.locals))
	acc: [dynamic]Access
	repeated := find_repeated(body)
	for block, i in body.blocks {
		if !b.reachable[i] { continue }
		for s in block.stmts {
			accesses_of(body, s, inout acc)
			for a in acc {
				if a.place.local == GLOBAL || a.kind != .Write && a.kind != .Borrow_Mut && a.kind != .Raw { continue }
				origins[a.place.local].writes += 1
				origins[a.place.local].block = Block_Id(i)
				if s.kind == .Assign && s.value.kind == .Use && a.kind == .Write {
					origins[a.place.local].from, origins[a.place.local].copied = s.value.a, true
				}
			}
		}
	}
	b.fixed = make([dynamic]Bound, len(body.locals))
	for l, i in body.locals {
		o := origins[i]
		if kind_of(c, l.type) == .Ref || !is_scalar(c, l.type) { continue }
		if l.param { if o.writes == 0 { b.fixed[i] = Bound{.Local, i} }; continue }
		if o.writes == 1 && !repeated[o.block] { b.fixed[i] = Bound{.Local, i} }
	}
	// Temporaries follow what they are made from.
	for i in 0..<len(body.locals) {
		o := origins[i]
		if body.locals[i].param || o.writes != 1 || !o.copied { continue }
		if known := bound_of(c, b, o.from); known.kind != .Unknown { b.fixed[i] = known }
	}
}

@(private)
bound_of :: proc(c: Checker, b: Borrows, o: Operand) -> Bound {
	#partial switch o.kind {
	case .Const:
		e := c.exprs[o.value]
		if e.kind == .Const_Int && is_index(e.int_val) { return Bound{.Number, int(e.int_val.lo)} }
	case .Copy: if o.place.local != GLOBAL && o.place.proj.count == 0 { return b.fixed[o.place.local] }
	}
	return Bound{}
}

@(private)
cut_of :: proc(c: Checker, b: Borrows, v: Rvalue) -> Cut {
	out: Cut
	if v.kind != .Slice { return out }
	out.low = bound_of(c, b, v.a) if v.has_a else Bound{.Number, 0}
	if v.has_b { out.high = bound_of(c, b, v.b) }
	return out
}

// Whether what ends at `high` ends before something that starts at `low`.
@(private)
ends_before :: proc(high, low: Bound) -> bool {
	if high.kind == .Number && low.kind == .Number { return high.value <= low.value }
	return high.kind == .Local && low.kind == .Local && high.value == low.value
}

@(private)
loan_of :: proc(b: Borrows, block, index: int) -> int {
	loan, ok := b.loan_at[[2]int{block, index}]
	return loan if ok else -1
}

@(private)
check_borrows :: proc(c: Checker, inout found: Sink, body: Body) {
	b: Borrows
	for l in body.locals {
		first := b.slots
		add_slots(c, inout b, l.type)
		append(inout b.of, Slots{first, b.slots-first, true})
	}
	b.reachable = reachable_blocks(body)
	find_fixed(c, inout b, body)
	b.loans_of = make([dynamic][dynamic]int, len(body.locals))
	for block, i in body.blocks {
		if !b.reachable[i] { continue }
		for s, j in block.stmts {
			if s.kind != .Assign || !makes_loan(c, body, s.value) { continue }
			b.loan_at[[2]int{i, j}] = len(b.loans)
			append(inout b.loans_of[s.value.place.local], len(b.loans))
			append(inout b.loans, Loan{s.value.place, s.value.mut, s.span, s.value.kind == .Slice, cut_of(c, b, s.value)})
		}
	}
	if len(b.loans) == 0 { return }
	b.reported = make([dynamic]bool, len(b.loans))
	b.lent = make_bits(b.slots)
	for list, i in b.loans_of { if len(list) > 0 { set_all(inout b.lent, b.of[i]) } }
	b.order = forward_order(body, 0, Block_Id(len(body.blocks)))
	compute_liveness(c, inout b, body)

	// What is held at the start of each block. What is held by a slot that nobody looks at any more is
	// left out, so that in a long procedure each block only knows about what is going on around it.
	sets := make_sets(len(b.loans))
	entry, wanted := make([dynamic]Held, len(body.blocks)), make([dynamic]Bits, len(body.blocks))
	for i in b.order {
		wanted[i] = clone(b.live_in[i])
		unite(inout wanted[i], b.lent)
	}
	due := make([dynamic]bool, len(body.blocks))
	for i in b.order { due[i] = true }
	for changed := true; changed; {
		changed = false
		for i in b.order {
			if !due[i] { continue }
			due[i] = false
			state := clone(entry[i])
			for s, j in body.blocks[i].stmts { transfer(c, b, inout sets, body, s, inout state, loan_of(b, int(i), j)) }
			term := body.blocks[i].term
			for k in 0..<int(term.targets.count) {
				t := target_at(body, term, k)
				if join_held(inout sets, inout entry[t], state, wanted[t]) { due[t], changed = true, true }
			}
		}
	}

	acc: [dynamic]Access
	for block, i in body.blocks {
		if !b.reachable[i] { continue }
		// The statements are looked at from the first one on, but what is live is known from the last one
		// back. So that is done first, and then undone step by step.
		n := len(block.stmts)
		live := live_at_end(b, body, Block_Id(i))
		flips: [dynamic]int
		marks := make([dynamic]int, n+1) // what the statement j changed starts at marks[j+1]
		for j := n - 1; j >= 0; j -= 1 {
			marks[j+1] = len(flips)
			step_liveness(c, b, body, block.stmts[j], inout acc, inout live, inout flips)
		}
		marks[0] = len(flips)
		state := clone(entry[i])
		for s, j in block.stmts {
			if s.kind == .Leave {
				// Nothing that is cleaned up here is looked at again, so what is live is the same all through it.
				for k := marks[j] - 1; k >= marks[j+1]; k -= 1 { flip(inout live, flips[k]) }
				for k in 0..<int(s.args.count) {
					item := cleanup_at(body, s.args, k)
					if len(b.loans_of[item.local]) == 0 && b.of[item.local].count == 0 { continue }
					part := Stmt{kind = .Drop, place = place_of(item.local), span = s.span}
					if item.drop { check_loans(c, inout found, inout b, sets, body, Access{.Drop, part.place, s.span, false}, part, state, live, Block_Id(i), j) }
					part.kind = .Dead
					check_loans(c, inout found, inout b, sets, body, Access{.Dead, part.place, s.span, false}, part, state, live, Block_Id(i), j)
					end_storage(c, b, inout sets, body, item.local, inout state)
				}
				continue
			}
			accesses_of(body, s, inout acc)
			flipped := false
			for a in acc {
				// A write happens once the statement is done with its operands.
				if a.kind == .Write && !flipped {
					for k := marks[j] - 1; k >= marks[j+1]; k -= 1 { flip(inout live, flips[k]) }
					flipped = true
				}
				check_loans(c, inout found, inout b, sets, body, a, s, state, live, Block_Id(i), j)
			}
			if !flipped { for k := marks[j] - 1; k >= marks[j+1]; k -= 1 { flip(inout live, flips[k]) } }
			transfer(c, b, inout sets, body, s, inout state, loan_of(b, i, j))
		}
		if block.term.kind == .Return { check_self_borrow(c, inout found, inout b, sets, body, state) }
	}
}

// Borrowing through a raw pointer or from a global is the business of the `unsafe` block doing it. A
// shared slice of a shared slice borrows from the same owner, so it needs no loan of its own.
@(private)
makes_loan :: proc(c: Checker, body: Body, v: Rvalue) -> bool {
	if v.kind != .Ref && v.kind != .Slice && v.kind != .Lookup || v.place.local == GLOBAL { return false }
	t := root_type(c, body, v.place)
	for i in 0..<int(v.place.proj.count) {
		p := proj_at(body, v.place, i)
		if p.kind == .Deref && kind_of(c, t) != .Ref || kind_of(c, t) == .Multi_Pointer { return false }
		t = project_type(c, t, p)
	}
	if v.kind != .Slice { return true }
	kind := kind_of(c, t)
	if kind == .String || kind == .Multi_Pointer { return false }
	return kind != .Slice || is_lent_slice(c, body, v.place)
}

// `s^` of a parameter `inout s: []T`: the one kind of slice that is exclusive.
@(private)
is_lent_slice :: proc(c: Checker, body: Body, p: Place) -> bool {
	if p.local == GLOBAL || p.proj.count != 1 || proj_at(body, p, 0).kind != .Deref { return false }
	l := body.locals[p.local]
	return l.param && l.mode == .Inout && kind_of(c, c.types.all[l.type].elem) == .Slice
}

// Liveness of borrow-holding locals.

// Goes back over one statement. `flips` gets the slots that change, one twice if it changes back.
@(private)
step_liveness :: proc(c: Checker, b: Borrows, body: Body, s: Stmt, inout acc: [dynamic]Access, inout live: Bits, inout flips: [dynamic]int) {
	if s.kind == .Leave {
		for i in 0..<int(s.args.count) { end_liveness(b, body, cleanup_at(body, s.args, i).local, inout live, inout flips) }
		return
	}
	accesses_of(body, s, inout acc)
	for i := len(acc) - 1; i >= 0; i -= 1 {
		a := acc[i]
		slots := slots_of(c, b, body, a.place)
		if slots.count == 0 { continue }
		switch a.kind {
		case .Read, .Move, .Borrow, .Borrow_Mut, .Raw: turn_all(inout live, slots, true, inout flips)
		case .Write, .Drop:
			// Destroying a value that holds borrows does not look at what they refer to.
			if is_indirect(c, body, a.place) { turn_all(inout live, slots, true, inout flips) } else if a.kind == .Write && slots.exact { turn_all(inout live, slots, false, inout flips) }
		case .Dead: end_liveness(b, body, a.place.local, inout live, inout flips)
		}
	}
	for i in 0..<int(s.keep.count) { turn_all(inout live, b.of[kept_at(body, s.keep, i)], true, inout flips) }
}

// What an `inout` parameter refers to stays with the caller.
@(private)
end_liveness :: proc(b: Borrows, body: Body, id: Local_Id, inout live: Bits, inout flips: [dynamic]int) {
	if !is_lent_param(body, id) { turn_all(inout live, b.of[id], false, inout flips) }
}

@(private)
is_lent_param :: proc(body: Body, id: Local_Id) -> bool { return body.locals[id].param && body.locals[id].mode == .Inout }

@(private)
kept_at :: proc(body: Body, l: List, i: int) -> Local_Id { return body.kept[int(l.first)+i] }

@(private)
live_at_end :: proc(b: Borrows, body: Body, i: Block_Id) -> Bits {
	live := make_bits(b.slots)
	t := body.blocks[i].term
	for k in 0..<int(t.targets.count) { unite(inout live, b.live_in[target_at(body, t, k)]) }
	if t.kind == .Return {
		set_all(inout live, b.of[RETURN])
		for p in 1..=body.params { if body.locals[p].mode == .Inout { set_all(inout live, b.of[p]) } }
	}
	return live
}

@(private)
compute_liveness :: proc(c: Checker, inout b: Borrows, body: Body) {
	acc: [dynamic]Access
	flips: [dynamic]int
	b.live_in = make([dynamic]Bits, len(body.blocks))
	for i in b.order { b.live_in[i] = make_bits(b.slots) }
	for changed := true; changed; {
		changed = false
		for k := len(b.order) - 1; k >= 0; k -= 1 {
			i := b.order[k]
			live := live_at_end(b, body, i)
			for j := len(body.blocks[i].stmts) - 1; j >= 0; j -= 1 {
				clear(inout flips)
				step_liveness(c, b, body, body.blocks[i].stmts[j], inout acc, inout live, inout flips)
			}
			if unite(inout b.live_in[i], live) { changed = true }
		}
	}
}

// Flow of loans between locals.

// Whether storing into a `t` that was lent out can plant a borrow in it. A lent slice cannot be
// redirected, only its elements can change.
@(private)
can_absorb :: proc(c: Checker, t: Type_Id) -> bool {
	lent := c.types.all[t].elem
	return has_borrow(c, c.types.all[lent].elem if kind_of(c, lent) == .Slice else lent)
}

// Adds loans to the value at `p` and to everything it exclusively borrows, also if `p` itself had them before:
// what it borrows may have become known later.
@(private)
absorb_loans :: proc(c: Checker, b: Borrows, inout sets: Sets, body: Body, inout state: Held, p: Place, loans: int) {
	seen: [dynamic]int
	absorb_behind(c, b, inout sets, body, inout state, p, loans, inout seen)
}

@(private="file")
among :: proc(list: []int, x: int) -> bool {
	for y in list { if y == x { return true } }
	return false
}

// `seen` has the loans that this was done for.
@(private="file")
absorb_behind :: proc(c: Checker, b: Borrows, inout sets: Sets, body: Body, inout state: Held, p: Place, loans: int, inout seen: [dynamic]int) {
	slots := slots_of(c, b, body, p)
	if slots.count == 0 || loans == 0 { return }
	incoming := union_of(inout sets, half_of(inout sets, loans, NEAR_FAR), half_of(inout sets, loans, FAR))
	if crossings(c, body, p) == 0 { incoming = union_of(inout sets, incoming, half_of(inout sets, loans, NEAR)) }
	for i in slots.first..<slots.first+slots.count {
		old := held_by(state, i)
		new := union_of(inout sets, old, incoming)
		if new != old { hold_set(inout state, i, new) }
	}
	// Slices inside of a struct are shared: nothing can be stored through them.
	if k := kind_of(c, body.locals[p.local].type); k != .Ref && k != .Slice { return }
	for i := next_loan(sets, state, slots, 0); i >= 0; i = next_loan(sets, state, slots, i+1) {
		if !b.loans[i].mut || among(seen[:], i) { continue }
		append(inout seen, i)
		absorb_behind(c, b, inout sets, body, inout state, b.loans[i].place, loans, inout seen)
	}
}

@(private)
gather :: proc(c: Checker, b: Borrows, inout sets: Sets, body: Body, state: Held, o: Operand) -> int {
	if o.kind != .Copy && o.kind != .Move { return 0 }
	slots := slots_of(c, b, body, o.place)
	if slots.count == 0 || kind_of(c, o.type) != .Ref && !has_borrow(c, o.type) { return 0 }
	behind := crossings(c, body, o.place) > 0
	out := 0
	for i in slots.first..<slots.first+slots.count {
		held := held_by(state, i)
		near, far := half_of(inout sets, held, FAR_NEAR if behind else NEAR), half_of(inout sets, held, FAR)
		out = union_of(inout sets, out, union_of(inout sets, near, far))
	}
	return out
}

// What the parts of `o` hold becomes what the slots from `first` on hold, one by one if they match.
@(private)
gather_parts :: proc(c: Checker, b: Borrows, inout sets: Sets, body: Body, state: Held, o: Operand, inout into: [dynamic]int, first, count: int) {
	if o.kind != .Copy && o.kind != .Move { return }
	from := slots_of(c, b, body, o.place)
	if from.exact && from.count == count {
		for i in 0..<count { into[first+i] = union_of(inout sets, into[first+i], held_by(state, from.first+i)) }
		return
	}
	held := gather(c, b, inout sets, body, state, o)
	for i in 0..<count { into[first+i] = union_of(inout sets, into[first+i], held) }
}

// What a value of type `to` may hold after a procedure saw the argument `o`.
@(private)
gather_argument :: proc(c: Checker, b: Borrows, inout sets: Sets, body: Body, state: Held, o: Operand, to: Type_Id, elements := false) -> int {
	loans := gather(c, b, inout sets, body, state, o)
	if loans == 0 { return 0 }
	near, far: [dynamic]int
	kind := kind_of(c, o.type)
	for x in sets.all[loans] {
		if x >= sets.n {
			if fits(c, body, to, b.loans[x-sets.n]) { append(inout far, x-sets.n) }
			continue
		}
		if elements && (kind == .Ref || kind == .Slice) { continue }
		if kind == .Ref {
			// Only what the lent value itself stores can be sliced, and only if the types fit.
			lent := b.loans[x].place
			t := place_type(c, body, lent)
			fits := is_lent_slice(c, body, lent) if kind_of(c, t) == .Slice else can_point_into(c, to, t)
			if !fits { continue }
		}
		// A slice reaches its elements and nothing around them; text reaches bytes.
		if kind == .Slice && !sema.can_point_among(c, to, c.types.all[o.type].elem) { continue }
		if kind == .String && !can_point_into(c, to, sema.T_OWNED) { continue }
		append(inout near, x)
	}
	all := merge(near[:], far[:])
	return both_halves(inout sets, all[:])
}

// Borrows of storage that ends were judged by then; a new round of the loop starts afresh. What the local
// held itself is of no use to anybody any more.
@(private)
end_storage :: proc(c: Checker, b: Borrows, inout sets: Sets, body: Body, id: Local_Id, inout state: Held) {
	gone: [dynamic]int
	for i in b.loans_of[id] { if !is_indirect(c, body, b.loans[i].place) { append(inout gone, i) } }
	if len(gone) > 0 {
		kept: Held
		for h in state {
			set := without(inout sets, int(h.set), gone[:])
			if set != 0 { append(inout kept, Holding{h.slot, u32(set)}) }
		}
		state = kept
	}
	if is_lent_param(body, id) { return }
	for i in b.of[id].first..<b.of[id].first+b.of[id].count { hold_set(inout state, i, 0) }
}

@(private)
transfer :: proc(c: Checker, b: Borrows, inout sets: Sets, body: Body, s: Stmt, inout state: Held, loan: int) {
	#partial switch s.kind {
	case .Dead: end_storage(c, b, inout sets, body, s.place.local, inout state)
	case .Leave:
		for i in 0..<int(s.args.count) {
			id := cleanup_at(body, s.args, i).local
			if len(b.loans_of[id]) > 0 || b.of[id].count > 0 { end_storage(c, b, inout sets, body, id, inout state) }
		}
	case .Assign:
		dest := slots_of(c, b, body, s.place)
		if dest.count == 0 { return }
		loans := 0
		parted := make([dynamic]int, dest.count)
		v := s.value
		#partial switch v.kind {
		case .Ref, .Slice, .Lookup:
			if v.missing == .Insert {
				// The map keeps the key.
				key := gather_argument(c, b, inout sets, body, state, v.a, place_type(c, body, v.place))
				absorb_loans(c, b, inout sets, body, inout state, v.place, key)
			}
			slots := slots_of(c, b, body, v.place)
			depth := crossings(c, body, v.place)
			if v.kind == .Slice && kind_of(c, place_type(c, body, v.place)) == .Slice { depth += 1 }
			for from in slots.first..<slots.first+slots.count {
				held := held_by(state, from)
				if depth == 0 { loans = union_of(inout sets, loans, half_of(inout sets, held, NEAR_FAR)) } else if depth == 1 || v.kind != .Slice {
					loans = union_of(inout sets, loans, half_of(inout sets, held, NEAR))
				}
				if depth > 1 { loans = union_of(inout sets, loans, half_of(inout sets, held, FAR_NEAR)) }
				loans = union_of(inout sets, loans, half_of(inout sets, held, FAR))
			}
			if loan >= 0 {
				alone: [dynamic]int
				append(inout alone, loan)
				number := intern(inout sets, sink alone)
				loans = union_of(inout sets, loans, number)
			}
		case .Aggregate:
			if dest.exact && is_split(c, v.type) {
				fields := c.types.all[v.type].fields
				at := 0
				for i in 0..<int(fields.count) {
					n := width(c, c.types.fields[int(fields.first)+i].type)
					gather_parts(c, b, inout sets, body, state, operand_at(body, v.ops, i), inout parted, at, n)
					at += n
				}
			} else { for i in 0..<int(v.ops.count) { loans = union_of(inout sets, loans, gather(c, b, inout sets, body, state, operand_at(body, v.ops, i))) } }
		case .Use:
			if dest.exact && v.a.type == v.type { gather_parts(c, b, inout sets, body, state, v.a, inout parted, 0, dest.count) } else { loans = gather(c, b, inout sets, body, state, v.a) }
		case .Cast, .Transmute, .Wrap: loans = gather(c, b, inout sets, body, state, v.a)
		}
		for i in 0..<dest.count { parted[i] = union_of(inout sets, parted[i], loans) }
		store(c, b, inout sets, body, inout state, s.place, dest, parted[:])
	case .Call, .Builtin:
		dest := slots_of(c, b, body, s.place) if s.has_place else Slots{}
		if dest.count > 0 {
			parted := make([dynamic]int, dest.count)
			// What `pop` and `clone` return came out of the array; it does not borrow the array itself.
			elements := s.kind == .Builtin && (s.builtin == .Pop || s.builtin == .Clone || s.builtin == .Delete_Key)
			for k in 0..<dest.count {
				to := b.types[dest.first+k] if dest.exact else place_type(c, body, s.place)
				for i in 0..<int(s.args.count) { parted[k] = union_of(inout sets, parted[k], gather_argument(c, b, inout sets, body, state, operand_at(body, s.args, i), to, elements)) }
			}
			store(c, b, inout sets, body, inout state, s.place, dest, parted[:])
		}
		// Without lifetimes in signatures, assume that anything lent exclusively may now refer to
		// anything else that was passed.
		for i in 0..<int(s.args.count) {
			o := operand_at(body, s.args, i)
			if kind_of(c, o.type) != .Ref || !c.types.all[o.type].mut || !can_absorb(c, o.type) { continue }
			loans := 0
			for j in 0..<int(s.args.count) { if i != j { loans = union_of(inout sets, loans, gather_argument(c, b, inout sets, body, state, operand_at(body, s.args, j), c.types.all[o.type].elem)) } }
			slots := slots_of(c, b, body, o.place)
			for k := next_loan(sets, state, slots, 0); k >= 0; k = next_loan(sets, state, slots, k+1) {
				if b.loans[k].mut { absorb_in_parts(c, b, inout sets, body, inout state, b.loans[k].place, loans) }
			}
		}
	}
}

// Whether a value of type `to` can hold a view of what was lent. A slice reaches its elements and nothing around them.
@(private)
fits :: proc(c: Checker, body: Body, to: Type_Id, l: Loan) -> bool {
	t := place_type(c, body, l.place)
	if kind_of(c, to) == .Ref { return true }
	return sema.can_point_among(c, to, c.types.all[t].elem) if kind_of(c, t) == .Slice else can_point_into(c, to, t)
}

// Adds loans to the value at `p`, which was lent to a procedure. That may also have moved what one part of the value holds,
// or something behind that, to any other part. Either way only where the types fit.
@(private)
absorb_in_parts :: proc(c: Checker, b: Borrows, inout sets: Sets, body: Body, inout state: Held, p: Place, loans: int) {
	slots := slots_of(c, b, body, p)
	if slots.count < 2 {
		absorb_loans(c, b, inout sets, body, inout state, p, loans)
		return
	}
	all := loans
	for i in slots.first..<slots.first+slots.count { all = union_of(inout sets, all, held_by(state, i)) }
	all = union_of(inout sets, half_of(inout sets, all, NEAR), half_of(inout sets, all, FAR_NEAR))
	for i in slots.first..<slots.first+slots.count {
		fitting: [dynamic]int
		for k in sets.all[all] { if fits(c, body, b.types[i], b.loans[k]) { append(inout fitting, k) } }
		more := both_halves(inout sets, fitting[:])
		hold_set(inout state, i, union_of(inout sets, held_by(state, i), more))
	}
}

@(private)
store :: proc(c: Checker, b: Borrows, inout sets: Sets, body: Body, inout state: Held, p: Place, slots: Slots, parted: []int) {
	if slots.exact {
		for i in 0..<slots.count { hold_set(inout state, slots.first+i, parted[i]) }
		return
	}
	if t := place_type(c, body, p); kind_of(c, t) == .Ref || has_borrow(c, t) {
		for part in parted { absorb_loans(c, b, inout sets, body, inout state, p, part) }
	}
}

// Conflicts.

@(private)
overlaps :: proc(c: Checker, b: Borrows, body: Body, a: Access, s: Stmt, l: Loan) -> bool {
	if a.place.local != l.place.local { return false }
	n := int(min(a.place.proj.count, l.place.proj.count))
	for i in 0..<n {
		x, y := proj_at(body, a.place, i), proj_at(body, l.place, i)
		if x.kind == .Field && y.kind == .Field && x.index != y.index { return false }
		if x.kind == .Index && y.kind == .Index && x.index > 0 && y.index > 0 && x.index != y.index { return false }
		if x.kind == .Key && y.kind == .Value || x.kind == .Value && y.kind == .Key { return false }
	}
	rest := List{l.place.proj.first+u32(n), l.place.proj.count-u32(n)}
	// Lending an element does not touch the length stored next to it.
	if a.bound && (rest.count > 0 && proj_at(body, l.place, n).kind == .Index || rest.count == 0 && l.sliced) { return false }
	// Parts of one sequence that do not meet.
	lent := l.cut if l.sliced && rest.count == 0 else element_cut(body, l.place, n)
	wanted := element_cut(body, a.place, n)
	if (a.kind == .Borrow || a.kind == .Borrow_Mut) && s.kind == .Assign && s.value.kind == .Slice && int(a.place.proj.count) == n { wanted = cut_of(c, b, s.value) }
	if ends_before(lent.high, wanted.low) || ends_before(wanted.high, lent.low) { return false }
	// Replacing or ending a reference leaves alone what it refers to.
	if a.kind == .Write || a.kind == .Drop || a.kind == .Dead {
		if rest.count > 0 && leads_away(c, body, place_type(c, body, a.place), rest) { return false }
	}
	return true
}

// The element that the path of `p` goes through after its first `n` steps, if that is known.
@(private)
element_cut :: proc(body: Body, p: Place, n: int) -> Cut {
	if int(p.proj.count) <= n { return Cut{} }
	q := proj_at(body, p, n)
	if q.kind != .Index || q.index == 0 { return Cut{} }
	return Cut{Bound{.Number, q.index-1}, Bound{.Number, q.index}}
}

@(private)
check_loans :: proc(c: Checker, inout found: Sink, inout b: Borrows, sets: Sets, body: Body, a: Access, s: Stmt, state: Held, live: Bits, block: Block_Id, index: int) {
	if a.place.local == GLOBAL || a.kind == .Raw { return }
	broken: [dynamic]int // the loans that this access would break if they were live
	for i in b.loans_of[a.place.local] {
		l := b.loans[i]
		if b.reported[i] || (a.kind == .Read || a.kind == .Borrow) && !l.mut { continue }
		if overlaps(c, b, body, a, s, l) { append(inout broken, i) }
	}
	if len(broken) == 0 { return }
	first, last := sets.n, u32(0)
	for h in state {
		if h.set == last || !has(live, int(h.slot)) { continue }
		last = h.set
		for x in sets.all[h.set] { if x%sets.n < first && contains(broken[:], x%sets.n) { first = x % sets.n } }
	}
	if first == sets.n { return }
	b.reported[first] = true
	report_conflict(c, inout found, b, sets, body, a, s, first, state, block, index)
}

@(private)
report_conflict :: proc(c: Checker, inout found: Sink, b: Borrows, sets: Sets, body: Body, a: Access, s: Stmt, loan: int, state: Held, block: Block_Id, index: int) {
	how :: proc(mut: bool) -> string { return "`inout`" if mut else "`in`" }
	l := b.loans[loan]
	name, lent := describe(c, body, a.place), describe(c, body, l.place)
	switch a.kind {
	case .Read, .Borrow:
		same := name == lent
		d := error(inout found, "E0502", a.span, fmt.aprintf("cannot %s %s because %s is already borrowed as `inout`", "borrow" if a.kind == .Borrow else "read", name, "it" if same else lent),
			"shared access while the exclusive borrow is active")
		label(d, inout found, l.span, fmt.aprintf("first borrowed as %s here", how(l.mut)))
		later_use(c, inout found, b, sets, body, d, loan, state, block, index)
		help(d, inout found, "finish using the `inout` borrow before looking at the value")
	case .Borrow_Mut:
		if l.mut {
			d := error(inout found, "E0499", a.span, fmt.aprintf("cannot borrow %s as `inout` more than once at a time", name), "second `inout` borrow here")
			label(d, inout found, l.span, "first `inout` borrow here")
			later_use(c, inout found, b, sets, body, d, loan, state, block, index)
			help(d, inout found, "an `inout` borrow is exclusive: pass different values, or make the calls one after another")
			return
		}
		d := error(inout found, "E0502", a.span, fmt.aprintf("cannot borrow %s as `inout` because it is also borrowed as `in`", name), "exclusive borrow here")
		label(d, inout found, l.span, "shared borrow here")
		later_use(c, inout found, b, sets, body, d, loan, state, block, index)
		help(d, inout found, "finish using the shared borrow first, or work on a `clone`")
	case .Move:
		d := error(inout found, "E0505", a.span, fmt.aprintf("cannot move %s because it is borrowed", name), "moved here while the borrow is active")
		label(d, inout found, l.span, fmt.aprintf("borrowed as %s here", how(l.mut)))
		later_use(c, inout found, b, sets, body, d, loan, state, block, index)
		help(d, inout found, "end the borrow before giving the value away")
	case .Write, .Drop, .Dead, .Raw:
		if a.kind == .Write || s.overwrites {
			d := error(inout found, "E0506", a.span, fmt.aprintf("cannot assign to %s because it is borrowed", name), "assigned here while the borrow is active")
			label(d, inout found, l.span, fmt.aprintf("borrowed as %s here", how(l.mut)))
			later_use(c, inout found, b, sets, body, d, loan, state, block, index)
			return
		}
		if s.edge {
			d := error(inout found, "E0505", l.span, fmt.aprintf("%s is moved on one path while it stays borrowed on another", name), "borrowed here, and used after the paths meet")
			label(d, inout found, declared(c, body, a.place), "dropped where the paths meet, because one of them moved it")
			later_use(c, inout found, b, sets, body, d, loan, state, block, index)
			return
		}
		owner := declared(c, body, a.place)
		what: string = name if owner.file != "" else "temporary value"
		d := error(inout found, "E0597", l.span, fmt.aprintf("%s does not live long enough", what), "borrowed value does not live long enough")
		label(d, inout found, owner, fmt.aprintf("%s is owned by this scope", what))
		label(d, inout found, a.span, fmt.aprintf("%s dropped here while still borrowed", what))
		if any_holds(sets, state, b.of[RETURN], loan) { help(d, inout found, "return the owned value itself, or fill a buffer the caller passes as `inout`") } else { help(d, inout found, "declare the owner in an outer scope, so that it outlives the borrow") }
	}
}

// Points at the use that keeps a loan alive.
@(private)
later_use :: proc(c: Checker, inout found: Sink, b: Borrows, sets: Sets, body: Body, d: Diag_Id, loan: int, state: Held, block: Block_Id, index: int) {
	Item :: struct { block: Block_Id, index: int }
	seen := make([dynamic]bool, len(body.blocks))
	queue: [dynamic]Item
	append(inout queue, Item{block, index+1})
	acc: [dynamic]Access
	for q := 0; q < len(queue); q += 1 {
		it := queue[q]
		for j in it.index..<len(body.blocks[it.block].stmts) {
			s := body.blocks[it.block].stmts[j]
			accesses_of(body, s, inout acc)
			for a in acc {
				if a.kind <= .Raw && any_holds(sets, state, slots_of(c, b, body, a.place), loan) {
					label(d, inout found, s.span, "the earlier borrow is used here")
					return
				}
			}
			for k in 0..<int(s.keep.count) {
				if any_holds(sets, state, b.of[kept_at(body, s.keep, k)], loan) { label(d, inout found, s.span, "the earlier borrow is used here"); return }
			}
		}
		term := body.blocks[it.block].term
		for k in 0..<int(term.targets.count) {
			t := target_at(body, term, k)
			if !seen[t] { seen[t] = true; append(inout queue, Item{t, 0}) }
		}
	}
}

// A lent value must not come back holding a borrow of itself: the caller could not know.
// Whether a place in what a parameter was lent lies behind a slice in there. Then it belongs to somebody else, who shares it.
@(private)
is_behind_slice :: proc(c: Checker, body: Body, p: Place) -> bool {
	t := root_type(c, body, p)
	for i in 0..<int(p.proj.count) {
		q := proj_at(body, p, i)
		// The elements of a slice that is itself lent as `inout` can be written to.
		is_lent := i == 1 && proj_at(body, p, 0).kind == .Deref
		if q.kind == .Index && kind_of(c, t) == .Slice && !is_lent { return true }
		t = project_type(c, t, q)
	}
	return false
}

@(private)
check_self_borrow :: proc(c: Checker, inout found: Sink, inout b: Borrows, sets: Sets, body: Body, state: Held) {
	for p in 1..=body.params {
		if body.locals[p].mode != .Inout { continue }
		for i in b.loans_of[p] {
			l := b.loans[i]
			if !any_holds(sets, state, b.of[p], i) || b.reported[i] || is_behind_slice(c, body, l.place) { continue }
			b.reported[i] = true
			d := error(inout found, "E0597", l.span, fmt.aprintf("%s would hold a borrow of itself after this procedure returns", describe(c, body, l.place)), "borrowed here")
			label(d, inout found, body.locals[p].span, "lent by the caller only for this call")
		}
	}
}
