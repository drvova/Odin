package mir

import "core:fmt"

// Non-lexical borrow checking. A loan is one borrow expression. Every local that can hold borrows
// carries the set of loans its value may stem from, and a loan is live while such a local is.
@(private)
Loan :: struct {
	place:  Place,
	mut:    bool,
	span:   Span,
	holder: Local_Id,
}

// loans[slot] for every borrow-holding local
@(private)
Held :: []Bits

@(private)
Borrows :: struct {
	sink:      ^Sink,
	body:      ^Body,
	loans:     [dynamic]Loan,
	loan_at:   map[[2]int]int, // of the statement at (block, index)
	slot:      []int,          // of each local, or -1
	slots:     int,
	live_in:   []Bits,
	reachable: []bool,
	reported:  []bool,
	acc:       [dynamic]Access,
}

@(private)
slot_of :: proc(c: ^Borrows, p: Place) -> int { return c.slot[p.local] if p.local != GLOBAL else -1 }

@(private)
check_borrows :: proc(sink: ^Sink, body: ^Body) {
	c := Borrows{sink = sink, body = body, slot = make([]int, len(body.locals)), acc = make([dynamic]Access)}
	c.loans = make([dynamic]Loan)
	c.loan_at = make(map[[2]int]int)
	for l, i in body.locals {
		c.slot[i] = -1
		if l.type.kind == .Ref || has_borrow(l.type) {
			c.slot[i] = c.slots
			c.slots += 1
		}
	}
	c.reachable = reachable_blocks(body)
	for b, i in body.blocks {
		if !c.reachable[i] { continue }
		for s, j in b.stmts {
			if s.kind != .Assign || !makes_loan(body, s.value) { continue }
			c.loan_at[{i, j}] = len(c.loans)
			append(&c.loans, Loan{s.value.place, s.value.mut, s.span, s.place.local})
		}
	}
	if len(c.loans) == 0 { return }
	c.reported = make([]bool, len(c.loans))
	compute_liveness(&c)

	preds := predecessors(body, c.reachable)
	n := len(body.blocks)
	entry, exit := make([]Held, n), make([]Held, n)
	for i in 0..<n { entry[i], exit[i] = make_held(&c), make_held(&c) }
	for changed := true; changed; {
		changed = false
		for b, i in body.blocks {
			if !c.reachable[i] { continue }
			for p in preds[i] { for s in 0..<c.slots { if unite(entry[i][s], exit[p][s]) { changed = true } } }
			state := copy_held(&c, entry[i])
			for s, j in b.stmts { transfer(&c, s, state, c.loan_at[{i, j}] or_else -1) }
			for s in 0..<c.slots { if unite(exit[i][s], state[s]) { changed = true } }
		}
	}

	for b, i in body.blocks {
		if !c.reachable[i] { continue }
		live := make([]Bits, len(b.stmts)+1)
		live[len(b.stmts)] = live_at_end(&c, Block_Id(i))
		for j := len(b.stmts)-1; j >= 0; j -= 1 {
			live[j] = make_bits(c.slots)
			copy(live[j], live[j+1])
			step_liveness(&c, b.stmts[j], live[j])
		}
		state := entry[i]
		for s, j in b.stmts {
			accesses_of(s, &c.acc)
			for a in c.acc {
				// A write happens once the statement is done with its operands.
				check_loans(&c, a, s, state, live[j+1] if a.kind == .Write else live[j], Block_Id(i), j)
			}
			transfer(&c, s, state, c.loan_at[{i, j}] or_else -1)
		}
		if b.term.kind == .Return { check_self_borrow(&c, state) }
	}
}

@(private)
make_held :: proc(c: ^Borrows) -> Held {
	h := make(Held, c.slots)
	for &b in h { b = make_bits(len(c.loans)) }
	return h
}

@(private)
copy_held :: proc(c: ^Borrows, from: Held) -> Held {
	h := make_held(c)
	for b, i in from { copy(h[i], b) }
	return h
}

// Borrowing through a raw pointer or from a global is the business of the `unsafe` block doing it. A
// shared slice of a shared slice borrows from the same owner, so it needs no loan of its own.
@(private)
makes_loan :: proc(body: ^Body, v: Rvalue) -> bool {
	if v.kind != .Ref && v.kind != .Slice || v.place.local == GLOBAL { return false }
	t := root_type(body, v.place)
	for p in v.place.proj {
		if p.kind == .Deref && t.kind != .Ref || t.kind == .Multi_Pointer { return false }
		t = project_type(t, p)
	}
	if v.kind == .Ref { return true }
	if t.kind == .String { return false }
	return t.kind != .Slice || root_type(body, v.place).kind == .Ref && root_type(body, v.place).mut
}

// Liveness of borrow-holding locals.

@(private)
step_liveness :: proc(c: ^Borrows, s: Stmt, live: Bits) {
	accesses_of(s, &c.acc)
	#reverse for a in c.acc {
		slot := slot_of(c, a.place)
		if slot < 0 { continue }
		switch a.kind {
		case .Read, .Move, .Borrow, .Borrow_Mut, .Raw: set(live, slot)
		case .Write, .Drop:
			// Destroying a value that holds borrows does not look at what they refer to.
			if is_indirect(root_type(c.body, a.place), a.place.proj) { set(live, slot) } else if a.kind == .Write && len(a.place.proj) == 0 { unset(live, slot) }
		case .Dead:
			// What an `inout` parameter refers to stays with the caller.
			if l := c.body.locals[a.place.local]; !(l.param && l.mode == .Inout) { unset(live, slot) }
		}
	}
	for k in s.keep { set(live, c.slot[k]) }
}

@(private)
live_at_end :: proc(c: ^Borrows, i: Block_Id) -> Bits {
	live := make_bits(c.slots)
	t := c.body.blocks[i].term
	for to in t.targets { unite(live, c.live_in[to]) }
	if t.kind == .Return {
		if c.slot[RETURN] >= 0 { set(live, c.slot[RETURN]) }
		for p in 1..=c.body.params { if c.body.locals[p].mode == .Inout { set(live, c.slot[p]) } }
	}
	return live
}

@(private)
compute_liveness :: proc(c: ^Borrows) {
	n := len(c.body.blocks)
	c.live_in = make([]Bits, n)
	for &b in c.live_in { b = make_bits(c.slots) }
	for changed := true; changed; {
		changed = false
		for i := n-1; i >= 0; i -= 1 {
			if !c.reachable[i] { continue }
			live := live_at_end(c, Block_Id(i))
			#reverse for s in c.body.blocks[i].stmts { step_liveness(c, s, live) }
			if unite(c.live_in[i], live) { changed = true }
		}
	}
}

// Flow of loans between locals.

// Whether storing into a `t` that was lent out can plant a borrow in it. A lent slice cannot be
// redirected, only its elements can change.
@(private)
can_absorb :: proc(t: ^Type) -> bool {
	return has_borrow(t.elem.elem if t.elem.kind == .Slice else t.elem)
}

// Adds loans to a local and to everything it exclusively borrows.
@(private)
absorb :: proc(c: ^Borrows, state: Held, slot: int, loans: Bits) {
	if slot < 0 || !unite(state[slot], loans) { return }
	for i := next_bit(state[slot], 0); i >= 0; i = next_bit(state[slot], i+1) {
		if c.loans[i].mut { absorb(c, state, slot_of(c, c.loans[i].place), loans) }
	}
}

@(private)
transfer :: proc(c: ^Borrows, s: Stmt, state: Held, loan: int) {
	gather :: proc(c: ^Borrows, state: Held, o: Operand, into: Bits, own := true) {
		if o.kind != .Copy && o.kind != .Move { return }
		slot := slot_of(c, o.place)
		if slot < 0 || o.type.kind != .Ref && !has_borrow(o.type) { return }
		for i := next_bit(state[slot], 0); i >= 0; i = next_bit(state[slot], i+1) {
			if own || c.loans[i].holder != o.place.local { set(into, i) }
		}
	}
	#partial switch s.kind {
	case .Dead:
		// Borrows of ended storage were judged here; a new round of the loop starts afresh.
		for l, i in c.loans {
			if l.place.local != s.place.local || is_indirect(root_type(c.body, l.place), l.place.proj) { continue }
			for held in state { unset(held, i) }
		}
	case .Assign:
		slot := slot_of(c, s.place)
		if slot < 0 { return }
		loans := make_bits(len(c.loans))
		v := s.value
		#partial switch v.kind {
		case .Ref, .Slice:
			if from := slot_of(c, v.place); from >= 0 { copy(loans, state[from]) }
			if loan >= 0 { set(loans, loan) }
		case .Aggregate: for o in v.ops { gather(c, state, o, loans) }
		case .Use, .Cast, .Transmute, .Wrap: gather(c, state, v.a, loans)
		}
		store(c, state, s.place, loans)
	case .Call, .Builtin:
		if s.has_place && slot_of(c, s.place) >= 0 {
			loans := make_bits(len(c.loans))
			// What `pop` and `clone` return came out of the array; it does not borrow the array itself.
			own := s.kind == .Call || s.builtin != .Pop && s.builtin != .Clone
			for o in s.args { gather(c, state, o, loans, own) }
			store(c, state, s.place, loans)
		}
		// Without lifetimes in signatures, assume that anything lent exclusively may now refer to
		// anything else that was passed.
		for o, i in s.args {
			if o.type.kind != .Ref || !o.type.mut || !can_absorb(o.type) { continue }
			loans := make_bits(len(c.loans))
			for other, j in s.args { if i != j { gather(c, state, other, loans) } }
			for l := next_bit(state[slot_of(c, o.place)], 0); l >= 0; l = next_bit(state[slot_of(c, o.place)], l+1) {
				if c.loans[l].mut { absorb(c, state, slot_of(c, c.loans[l].place), loans) }
			}
		}
	}
}

@(private)
store :: proc(c: ^Borrows, state: Held, p: Place, loans: Bits) {
	slot := slot_of(c, p)
	if len(p.proj) == 0 { copy(state[slot], loans); return }
	if t := place_type(c.body, p); t.kind == .Ref || has_borrow(t) { absorb(c, state, slot, loans) }
}

// Conflicts.

@(private)
overlaps :: proc(c: ^Borrows, a: Access, l: Loan) -> bool {
	if a.place.local != l.place.local { return false }
	n := min(len(a.place.proj), len(l.place.proj))
	for i in 0..<n {
		x, y := a.place.proj[i], l.place.proj[i]
		if x.kind == .Field && y.kind == .Field && x.index != y.index { return false }
	}
	// Replacing or ending a reference leaves alone what it refers to.
	if a.kind == .Write || a.kind == .Drop || a.kind == .Dead {
		if len(l.place.proj) > n && is_indirect(place_type(c.body, a.place), l.place.proj[n:]) { return false }
	}
	return true
}

@(private)
check_loans :: proc(c: ^Borrows, a: Access, s: Stmt, state: Held, live: Bits, block: Block_Id, index: int) {
	if a.place.local == GLOBAL { return }
	for l, i in c.loans {
		if l.place.local != a.place.local || c.reported[i] || (a.kind == .Read || a.kind == .Borrow) && !l.mut { continue }
		if a.kind == .Raw || !overlaps(c, a, l) { continue }
		holder := -1
		for slot := next_bit(live, 0); slot >= 0; slot = next_bit(live, slot+1) {
			if has(state[slot], i) { holder = slot; break }
		}
		if holder < 0 { continue }
		c.reported[i] = true
		report_conflict(c, a, s, l, i, state, block, index)
		return
	}
}

@(private)
report_conflict :: proc(c: ^Borrows, a: Access, s: Stmt, l: Loan, loan: int, state: Held, block: Block_Id, index: int) {
	name, lent := describe(c.body, a.place), describe(c.body, l.place)
	how :: proc(mut: bool) -> string { return "`inout`" if mut else "`in`" }
	first := fmt.aprintf("first borrowed as %s here", how(l.mut))
	switch a.kind {
	case .Read, .Borrow:
		d := error(c.sink, "E0502", a.span, fmt.aprintf("cannot %s %s because %s is already borrowed as `inout`", "borrow" if a.kind == .Borrow else "read", name, "it" if name == lent else lent),
			"shared access while the exclusive borrow is active")
		label(d, l.span, first)
		later_use(c, d, loan, state, block, index)
		help(d, "finish using the `inout` borrow before looking at the value")
	case .Borrow_Mut:
		if l.mut {
			d := error(c.sink, "E0499", a.span, fmt.aprintf("cannot borrow %s as `inout` more than once at a time", name), "second `inout` borrow here")
			label(d, l.span, "first `inout` borrow here")
			later_use(c, d, loan, state, block, index)
			help(d, "an `inout` borrow is exclusive: pass different values, or make the calls one after another")
			return
		}
		d := error(c.sink, "E0502", a.span, fmt.aprintf("cannot borrow %s as `inout` because it is also borrowed as `in`", name), "exclusive borrow here")
		label(d, l.span, "shared borrow here")
		later_use(c, d, loan, state, block, index)
		help(d, "finish using the shared borrow first, or work on a `clone`")
	case .Move:
		d := error(c.sink, "E0505", a.span, fmt.aprintf("cannot move %s because it is borrowed", name), "moved here while the borrow is active")
		label(d, l.span, fmt.aprintf("borrowed as %s here", how(l.mut)))
		later_use(c, d, loan, state, block, index)
		help(d, "end the borrow before giving the value away")
	case .Write, .Drop, .Dead, .Raw:
		if a.kind == .Write || s.overwrites {
			d := error(c.sink, "E0506", a.span, fmt.aprintf("cannot assign to %s because it is borrowed", name), "assigned here while the borrow is active")
			label(d, l.span, fmt.aprintf("borrowed as %s here", how(l.mut)))
			later_use(c, d, loan, state, block, index)
			return
		}
		if s.edge {
			d := error(c.sink, "E0505", l.span, fmt.aprintf("%s is moved on one path while it stays borrowed on another", name), "borrowed here, and used after the paths meet")
			label(d, declared(c.body, a.place), "dropped where the paths meet, because one of them moved it")
			later_use(c, d, loan, state, block, index)
			return
		}
		what := name if declared(c.body, a.place).file != "" else "temporary value"
		d := error(c.sink, "E0597", l.span, fmt.aprintf("%s does not live long enough", what), "borrowed value does not live long enough")
		label(d, declared(c.body, a.place), fmt.aprintf("%s is owned by this scope", what))
		label(d, a.span, fmt.aprintf("%s dropped here while still borrowed", what))
		if c.slot[RETURN] >= 0 && has(state[c.slot[RETURN]], loan) { help(d, "return the owned value itself, or fill a buffer the caller passes as `inout`") } else { help(d, "declare the owner in an outer scope, so that it outlives the borrow") }
	}
}

// Points at the use that keeps a loan alive.
@(private)
later_use :: proc(c: ^Borrows, d: ^Diagnostic, loan: int, state: Held, block: Block_Id, index: int) {
	seen := make([]bool, len(c.body.blocks))
	Item :: struct { block: Block_Id, index: int }
	queue := make([dynamic]Item)
	append(&queue, Item{block, index+1})
	acc := make([dynamic]Access)
	for q := 0; q < len(queue); q += 1 {
		it := queue[q]
		b := c.body.blocks[it.block]
		for s in b.stmts[it.index:] {
			accesses_of(s, &acc)
			for a in acc {
				slot := slot_of(c, a.place)
				if slot >= 0 && a.kind <= .Raw && has(state[slot], loan) {
					if s.span.file != "" { label(d, s.span, "the earlier borrow is used here") }
					return
				}
			}
			for k in s.keep { if has(state[c.slot[k]], loan) { label(d, s.span, "the earlier borrow is used here"); return } }
		}
		for t in b.term.targets { if !seen[t] { seen[t] = true; append(&queue, Item{t, 0}) } }
	}
}

// A lent value must not come back holding a borrow of itself: the caller could not know.
@(private)
check_self_borrow :: proc(c: ^Borrows, state: Held) {
	for p in 1..=c.body.params {
		if c.body.locals[p].mode != .Inout { continue }
		held := state[c.slot[p]]
		for i := next_bit(held, 0); i >= 0; i = next_bit(held, i+1) {
			l := c.loans[i]
			if l.place.local != Local_Id(p) || c.reported[i] { continue }
			c.reported[i] = true
			d := error(c.sink, "E0597", l.span, fmt.aprintf("%s would hold a borrow of itself after this procedure returns", describe(c.body, l.place)), "borrowed here")
			label(d, c.body.locals[p].span, "lent by the caller only for this call")
		}
	}
}
