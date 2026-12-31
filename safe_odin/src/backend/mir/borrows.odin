package mir

import "std:fmt"
import "sema"

// Non-lexical borrow checking. A loan is one borrow expression. Every local that can hold borrows
// carries the set of loans its value may stem from, and a loan is live while such a local is.
//
// The set has two halves. The near one has the loans of what the pointers in the value itself refer
// to, the far one those of anything behind these. A slice that is copied out from behind a reference
// was borrowed from its own owner, so it takes along the far half only.
@(private)
Loan :: struct {
	place:  Place,
	mut:    bool,
	span:   Span,
}

// For every slot: bit i is loan i in the near half, bit n+i the same loan in the far half.
@(private)
Held :: [dynamic]Bits

@(private)
Borrows :: struct {
	loans:     [dynamic]Loan,
	loan_at:   map[[2]int]int, // of the statement at (block, index)
	slot:      [dynamic]int,   // of each local, or -1
	slots:     int,
	live_in:   [dynamic]Bits,
	reachable: [dynamic]bool,
	reported:  [dynamic]bool,
}

@(private)
holds :: proc(b: Borrows, held: Bits, loan: int) -> bool { return has(held, loan) || has(held, len(b.loans)+loan) }

@(private)
make_loans :: proc(b: Borrows) -> Bits { return make_bits(2*len(b.loans)) }

// Adds the loans of either half of `from` to either half of `to`.
@(private)
pour :: proc(b: Borrows, inout to: Bits, from: Bits, from_far, to_far: bool) {
	n := len(b.loans)
	source, target := n if from_far else 0, n if to_far else 0
	for i in 0..<n { if has(from, source+i) { set(inout to, target+i) } }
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

@(private)
slot_of :: proc(b: Borrows, p: Place) -> int { return b.slot[p.local] if p.local != GLOBAL else -1 }

@(private)
loan_of :: proc(b: Borrows, block, index: int) -> int {
	loan, ok := b.loan_at[[2]int{block, index}]
	return loan if ok else -1
}

@(private)
check_borrows :: proc(c: Checker, inout found: Sink, body: Body) {
	b: Borrows
	for l in body.locals {
		if kind_of(c, l.type) == .Ref || has_borrow(c, l.type) {
			append(inout b.slot, b.slots)
			b.slots += 1
		} else { append(inout b.slot, -1) }
	}
	b.reachable = reachable_blocks(body)
	for block, i in body.blocks {
		if !b.reachable[i] { continue }
		for s, j in block.stmts {
			if s.kind != .Assign || !makes_loan(c, body, s.value) { continue }
			b.loan_at[[2]int{i, j}] = len(b.loans)
			append(inout b.loans, Loan{s.value.place, s.value.mut, s.span})
		}
	}
	if len(b.loans) == 0 { return }
	b.reported = make([dynamic]bool, len(b.loans))
	acc: [dynamic]Access
	compute_liveness(c, inout b, body, inout acc)

	preds := predecessors(body, b.reachable[:])
	entry, exit: [dynamic]Held
	for _ in 0..<len(body.blocks) {
		append(inout entry, make_held(b))
		append(inout exit, make_held(b))
	}
	for changed := true; changed; {
		changed = false
		for block, i in body.blocks {
			if !b.reachable[i] { continue }
			for p in preds[i] { for s in 0..<b.slots { if unite(inout entry[i][s], exit[p][s]) { changed = true } } }
			state := clone(entry[i])
			for s, j in block.stmts { transfer(c, b, body, s, inout state, loan_of(b, i, j)) }
			for s in 0..<b.slots { if unite(inout exit[i][s], state[s]) { changed = true } }
		}
	}

	for block, i in body.blocks {
		if !b.reachable[i] { continue }
		n := len(block.stmts)
		live := make([dynamic]Bits, n+1)
		live[n] = live_at_end(b, body, Block_Id(i))
		for j := n-1; j >= 0; j -= 1 {
			before := clone(live[j+1])
			step_liveness(c, b, body, block.stmts[j], inout acc, inout before)
			live[j] = before
		}
		// From here on the entry of this block is the state between its statements.
		for s, j in block.stmts {
			accesses_of(body, s, inout acc)
			for a in acc {
				// A write happens once the statement is done with its operands.
				check_loans(c, inout found, inout b, body, a, s, entry[i], live[j+1 if a.kind == .Write else j], Block_Id(i), j)
			}
			transfer(c, b, body, s, inout entry[i], loan_of(b, i, j))
		}
		if block.term.kind == .Return { check_self_borrow(c, inout found, inout b, body, entry[i]) }
	}
}

@(private)
make_held :: proc(b: Borrows) -> Held {
	h: Held
	for _ in 0..<b.slots { append(inout h, make_loans(b)) }
	return h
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

@(private)
step_liveness :: proc(c: Checker, b: Borrows, body: Body, s: Stmt, inout acc: [dynamic]Access, inout live: Bits) {
	accesses_of(body, s, inout acc)
	for i := len(acc)-1; i >= 0; i -= 1 {
		a := acc[i]
		slot := slot_of(b, a.place)
		if slot < 0 { continue }
		switch a.kind {
		case .Read, .Move, .Borrow, .Borrow_Mut, .Raw: set(inout live, slot)
		case .Write, .Drop:
			// Destroying a value that holds borrows does not look at what they refer to.
			if is_indirect(c, body, a.place) { set(inout live, slot) } else if a.kind == .Write && a.place.proj.count == 0 { unset(inout live, slot) }
		case .Dead:
			// What an `inout` parameter refers to stays with the caller.
			if l := body.locals[a.place.local]; !(l.param && l.mode == .Inout) { unset(inout live, slot) }
		}
	}
	for i in 0..<int(s.keep.count) { set(inout live, b.slot[kept_at(body, s.keep, i)]) }
}

@(private)
kept_at :: proc(body: Body, l: List, i: int) -> Local_Id { return body.kept[int(l.first)+i] }

@(private)
live_at_end :: proc(b: Borrows, body: Body, i: Block_Id) -> Bits {
	live := make_bits(b.slots)
	t := body.blocks[i].term
	for k in 0..<int(t.targets.count) { unite(inout live, b.live_in[target_at(body, t, k)]) }
	if t.kind == .Return {
		if b.slot[RETURN] >= 0 { set(inout live, b.slot[RETURN]) }
		for p in 1..=body.params { if body.locals[p].mode == .Inout { set(inout live, b.slot[p]) } }
	}
	return live
}

@(private)
compute_liveness :: proc(c: Checker, inout b: Borrows, body: Body, inout acc: [dynamic]Access) {
	n := len(body.blocks)
	for _ in 0..<n { append(inout b.live_in, make_bits(b.slots)) }
	for changed := true; changed; {
		changed = false
		for i := n-1; i >= 0; i -= 1 {
			if !b.reachable[i] { continue }
			live := live_at_end(b, body, Block_Id(i))
			for j := len(body.blocks[i].stmts)-1; j >= 0; j -= 1 { step_liveness(c, b, body, body.blocks[i].stmts[j], inout acc, inout live) }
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

// Adds loans to the value at `p` and to everything it exclusively borrows.
@(private)
absorb_loans :: proc(c: Checker, b: Borrows, body: Body, inout state: Held, p: Place, loans: Bits) {
	slot := slot_of(b, p)
	if slot < 0 { return }
	incoming := make_loans(b)
	if crossings(c, body, p) == 0 { pour(b, inout incoming, loans, false, false) }
	pour(b, inout incoming, loans, false, true)
	pour(b, inout incoming, loans, true, true)
	if !unite(inout state[slot], incoming) { return }
	// Slices inside of a struct are shared: nothing can be stored through them.
	if k := kind_of(c, body.locals[p.local].type); k != .Ref && k != .Slice { return }
	for l, i in b.loans { if l.mut && holds(b, state[slot], i) { absorb_loans(c, b, body, inout state, l.place, loans) } }
}

@(private)
gather :: proc(c: Checker, b: Borrows, body: Body, state: Held, o: Operand, inout into: Bits) {
	if o.kind != .Copy && o.kind != .Move { return }
	slot := slot_of(b, o.place)
	if slot < 0 || kind_of(c, o.type) != .Ref && !has_borrow(c, o.type) { return }
	pour(b, inout into, state[slot], crossings(c, body, o.place) > 0, false)
	pour(b, inout into, state[slot], true, true)
}

// What a value of type `to` may hold after a procedure saw the argument `o`.
@(private)
gather_argument :: proc(c: Checker, b: Borrows, body: Body, state: Held, o: Operand, to: Type_Id, inout into: Bits, elements := false) {
	loans := make_loans(b)
	gather(c, b, body, state, o, inout loans)
	pour(b, inout into, loans, true, false)
	pour(b, inout into, loans, true, true)
	kind := kind_of(c, o.type)
	if elements && (kind == .Ref || kind == .Slice) { return }
	for l, i in b.loans {
		if !has(loans, i) { continue }
		if kind == .Ref {
			// Only what the lent value itself stores can be sliced, and only if the types fit.
			t := place_type(c, body, l.place)
			fits := is_lent_slice(c, body, l.place) if kind_of(c, t) == .Slice else can_point_into(c, to, t)
			if !fits { continue }
		}
		// A slice reaches its elements and nothing around them; text reaches bytes.
		if kind == .Slice && !sema.can_point_among(c, to, c.types.all[o.type].elem) { continue }
		if kind == .String && !can_point_into(c, to, sema.T_OWNED) { continue }
		set(inout into, i)
		set(inout into, len(b.loans)+i)
	}
}

@(private)
transfer :: proc(c: Checker, b: Borrows, body: Body, s: Stmt, inout state: Held, loan: int) {
	#partial switch s.kind {
	case .Dead:
		// Borrows of ended storage were judged here; a new round of the loop starts afresh.
		for l, i in b.loans {
			if l.place.local != s.place.local || is_indirect(c, body, l.place) { continue }
			for slot in 0..<len(state) { unset(inout state[slot], i); unset(inout state[slot], len(b.loans)+i) }
		}
	case .Assign:
		if slot_of(b, s.place) < 0 { return }
		loans := make_loans(b)
		v := s.value
		#partial switch v.kind {
		case .Ref, .Slice, .Lookup:
			if v.missing == .Insert {
				// The map keeps the key.
				key := make_loans(b)
				gather_argument(c, b, body, state, v.a, place_type(c, body, v.place), inout key)
				absorb_loans(c, b, body, inout state, v.place, key)
			}
			if from := slot_of(b, v.place); from >= 0 {
				depth := crossings(c, body, v.place)
				if v.kind == .Slice && kind_of(c, place_type(c, body, v.place)) == .Slice { depth += 1 }
				if depth == 0 { pour(b, inout loans, state[from], false, true) } else if depth == 1 || v.kind != .Slice { pour(b, inout loans, state[from], false, false) }
				if depth > 1 { pour(b, inout loans, state[from], true, false) }
				pour(b, inout loans, state[from], true, true)
			}
			if loan >= 0 { set(inout loans, loan) }
		case .Aggregate: for i in 0..<int(v.ops.count) { gather(c, b, body, state, operand_at(body, v.ops, i), inout loans) }
		case .Use, .Cast, .Transmute, .Wrap: gather(c, b, body, state, v.a, inout loans)
		}
		store(c, b, body, inout state, s.place, sink loans)
	case .Call, .Builtin:
		if s.has_place && slot_of(b, s.place) >= 0 {
			loans := make_loans(b)
			// What `pop` and `clone` return came out of the array; it does not borrow the array itself.
			elements := s.kind == .Builtin && (s.builtin == .Pop || s.builtin == .Clone || s.builtin == .Delete_Key)
			to := place_type(c, body, s.place)
			for i in 0..<int(s.args.count) { gather_argument(c, b, body, state, operand_at(body, s.args, i), to, inout loans, elements) }
			store(c, b, body, inout state, s.place, sink loans)
		}
		// Without lifetimes in signatures, assume that anything lent exclusively may now refer to
		// anything else that was passed.
		for i in 0..<int(s.args.count) {
			o := operand_at(body, s.args, i)
			if kind_of(c, o.type) != .Ref || !c.types.all[o.type].mut || !can_absorb(c, o.type) { continue }
			loans := make_loans(b)
			for j in 0..<int(s.args.count) { if i != j { gather_argument(c, b, body, state, operand_at(body, s.args, j), c.types.all[o.type].elem, inout loans) } }
			for l, k in b.loans { if l.mut && holds(b, state[slot_of(b, o.place)], k) { absorb_loans(c, b, body, inout state, l.place, loans) } }
		}
	}
}

@(private)
store :: proc(c: Checker, b: Borrows, body: Body, inout state: Held, p: Place, sink loans: Bits) {
	if p.proj.count == 0 { state[slot_of(b, p)] = loans; return }
	if t := place_type(c, body, p); kind_of(c, t) == .Ref || has_borrow(c, t) { absorb_loans(c, b, body, inout state, p, loans) }
}

// Conflicts.

@(private)
overlaps :: proc(c: Checker, body: Body, a: Access, l: Loan) -> bool {
	if a.place.local != l.place.local { return false }
	n := int(min(a.place.proj.count, l.place.proj.count))
	for i in 0..<n {
		x, y := proj_at(body, a.place, i), proj_at(body, l.place, i)
		if x.kind == .Field && y.kind == .Field && x.index != y.index { return false }
		if x.kind == .Key && y.kind == .Value || x.kind == .Value && y.kind == .Key { return false }
	}
	rest := List{l.place.proj.first+u32(n), l.place.proj.count-u32(n)}
	// Lending an element does not touch the length stored next to it.
	if a.bound && rest.count > 0 && proj_at(body, l.place, n).kind == .Index { return false }
	// Replacing or ending a reference leaves alone what it refers to.
	if a.kind == .Write || a.kind == .Drop || a.kind == .Dead {
		if rest.count > 0 && leads_away(c, body, place_type(c, body, a.place), rest) { return false }
	}
	return true
}

@(private)
check_loans :: proc(c: Checker, inout found: Sink, inout b: Borrows, body: Body, a: Access, s: Stmt, state: Held, live: Bits, block: Block_Id, index: int) {
	if a.place.local == GLOBAL { return }
	for i in 0..<len(b.loans) {
		l := b.loans[i]
		if l.place.local != a.place.local || b.reported[i] || (a.kind == .Read || a.kind == .Borrow) && !l.mut { continue }
		if a.kind == .Raw || !overlaps(c, body, a, l) { continue }
		holder := -1
		for slot := next_bit(live, 0); slot >= 0; slot = next_bit(live, slot+1) {
			if holds(b, state[slot], i) { holder = slot; break }
		}
		if holder < 0 { continue }
		b.reported[i] = true
		report_conflict(c, inout found, b, body, a, s, i, state, block, index)
		return
	}
}

@(private)
report_conflict :: proc(c: Checker, inout found: Sink, b: Borrows, body: Body, a: Access, s: Stmt, loan: int, state: Held, block: Block_Id, index: int) {
	how :: proc(mut: bool) -> string { return "`inout`" if mut else "`in`" }
	l := b.loans[loan]
	name, lent := describe(c, body, a.place), describe(c, body, l.place)
	switch a.kind {
	case .Read, .Borrow:
		same := name == lent
		d := error(inout found, "E0502", a.span, fmt.aprintf("cannot %s %s because %s is already borrowed as `inout`", "borrow" if a.kind == .Borrow else "read", name, "it" if same else lent),
			"shared access while the exclusive borrow is active")
		label(d, inout found, l.span, fmt.aprintf("first borrowed as %s here", how(l.mut)))
		later_use(inout found, b, body, d, loan, state, block, index)
		help(d, inout found, "finish using the `inout` borrow before looking at the value")
	case .Borrow_Mut:
		if l.mut {
			d := error(inout found, "E0499", a.span, fmt.aprintf("cannot borrow %s as `inout` more than once at a time", name), "second `inout` borrow here")
			label(d, inout found, l.span, "first `inout` borrow here")
			later_use(inout found, b, body, d, loan, state, block, index)
			help(d, inout found, "an `inout` borrow is exclusive: pass different values, or make the calls one after another")
			return
		}
		d := error(inout found, "E0502", a.span, fmt.aprintf("cannot borrow %s as `inout` because it is also borrowed as `in`", name), "exclusive borrow here")
		label(d, inout found, l.span, "shared borrow here")
		later_use(inout found, b, body, d, loan, state, block, index)
		help(d, inout found, "finish using the shared borrow first, or work on a `clone`")
	case .Move:
		d := error(inout found, "E0505", a.span, fmt.aprintf("cannot move %s because it is borrowed", name), "moved here while the borrow is active")
		label(d, inout found, l.span, fmt.aprintf("borrowed as %s here", how(l.mut)))
		later_use(inout found, b, body, d, loan, state, block, index)
		help(d, inout found, "end the borrow before giving the value away")
	case .Write, .Drop, .Dead, .Raw:
		if a.kind == .Write || s.overwrites {
			d := error(inout found, "E0506", a.span, fmt.aprintf("cannot assign to %s because it is borrowed", name), "assigned here while the borrow is active")
			label(d, inout found, l.span, fmt.aprintf("borrowed as %s here", how(l.mut)))
			later_use(inout found, b, body, d, loan, state, block, index)
			return
		}
		if s.edge {
			d := error(inout found, "E0505", l.span, fmt.aprintf("%s is moved on one path while it stays borrowed on another", name), "borrowed here, and used after the paths meet")
			label(d, inout found, declared(c, body, a.place), "dropped where the paths meet, because one of them moved it")
			later_use(inout found, b, body, d, loan, state, block, index)
			return
		}
		owner := declared(c, body, a.place)
		what: string = name if owner.file != "" else "temporary value"
		d := error(inout found, "E0597", l.span, fmt.aprintf("%s does not live long enough", what), "borrowed value does not live long enough")
		label(d, inout found, owner, fmt.aprintf("%s is owned by this scope", what))
		label(d, inout found, a.span, fmt.aprintf("%s dropped here while still borrowed", what))
		if b.slot[RETURN] >= 0 && holds(b, state[b.slot[RETURN]], loan) { help(d, inout found, "return the owned value itself, or fill a buffer the caller passes as `inout`") } else { help(d, inout found, "declare the owner in an outer scope, so that it outlives the borrow") }
	}
}

// Points at the use that keeps a loan alive.
@(private)
later_use :: proc(inout found: Sink, b: Borrows, body: Body, d: Diag_Id, loan: int, state: Held, block: Block_Id, index: int) {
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
				slot := slot_of(b, a.place)
				if slot >= 0 && a.kind <= .Raw && holds(b, state[slot], loan) {
					label(d, inout found, s.span, "the earlier borrow is used here")
					return
				}
			}
			for k in 0..<int(s.keep.count) {
				if holds(b, state[b.slot[kept_at(body, s.keep, k)]], loan) { label(d, inout found, s.span, "the earlier borrow is used here"); return }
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
@(private)
check_self_borrow :: proc(c: Checker, inout found: Sink, inout b: Borrows, body: Body, state: Held) {
	for p in 1..=body.params {
		if body.locals[p].mode != .Inout { continue }
		for i in 0..<len(b.loans) {
			l := b.loans[i]
			if !holds(b, state[b.slot[p]], i) || l.place.local != Local_Id(p) || b.reported[i] { continue }
			b.reported[i] = true
			d := error(inout found, "E0597", l.span, fmt.aprintf("%s would hold a borrow of itself after this procedure returns", describe(c, body, l.place)), "borrowed here")
			label(d, inout found, body.locals[p].span, "lent by the caller only for this call")
		}
	}
}
