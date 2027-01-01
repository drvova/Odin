package mir

import "std:fmt"

// A leaf is the smallest part of an owning local that is tracked on its own: a struct is split into its
// fields, everything else is one leaf. A plain leaf owns nothing, so it is never dropped, but once it
// moved away with the struct around it, it is gone all the same.
@(private)
Leaf :: struct {
	local: Local_Id,
	deref: bool, // of an `inout` parameter: what the caller lent
	path:  List, // of `Moves.paths`
	plain: bool,
}

@(private)
Moves :: struct {
	leaves:    [dynamic]Leaf,
	paths:     [dynamic]int,          // field numbers
	of:        [dynamic][dynamic]int, // leaves of each local
	reachable: [dynamic]bool,
	order:     [dynamic]Block_Id,
	preds:     [dynamic][dynamic]Block_Id,
	reported:  [dynamic]bool,
}

@(private)
add_leaves :: proc(c: Checker, inout m: Moves, l: Leaf, t: Type_Id) {
	if !needs_drop(c, t) {
		if l.path.count == 0 { return }
		append(inout m.of[l.local], len(m.leaves))
		append(inout m.leaves, Leaf{l.local, l.deref, l.path, true})
		return
	}
	if kind_of(c, t) == .Struct || kind_of(c, t) == .Tuple {
		fields := c.types.all[t].fields
		for i in 0..<int(fields.count) {
			first := u32(len(m.paths))
			for j in 0..<int(l.path.count) {
				f := m.paths[int(l.path.first)+j]
				append(inout m.paths, f)
			}
			append(inout m.paths, i)
			add_leaves(c, inout m, Leaf{local = l.local, deref = l.deref, path = List{first, l.path.count+1}}, c.types.fields[int(fields.first)+i].type)
		}
		return
	}
	append(inout m.of[l.local], len(m.leaves))
	append(inout m.leaves, l)
}

@(private)
predecessors :: proc(body: Body, reachable: []bool) -> [dynamic][dynamic]Block_Id {
	preds := make([dynamic][dynamic]Block_Id, len(body.blocks))
	for b, i in body.blocks {
		if !reachable[i] { continue }
		next: for j in 0..<int(b.term.targets.count) {
			t := target_at(body, b.term, j)
			for k in 0..<j { if target_at(body, b.term, k) == t { continue next } }
			append(inout preds[t], Block_Id(i))
		}
	}
	return preds
}

@(private)
Relation :: enum { None, Covers, Inside } // the place covers the leaf, or lies strictly inside of it

@(private)
relate :: proc(m: Moves, body: Body, l: Leaf, p: Place) -> Relation {
	skip := 0
	if l.deref {
		if p.proj.count == 0 { return .None } // the reference itself
		skip = 1
	}
	for i in 0..<int(p.proj.count)-skip {
		if i == int(l.path.count) { return .Inside }
		q := proj_at(body, p, i+skip)
		if q.kind != .Field || q.index != m.paths[int(l.path.first)+i] { return .None }
	}
	return .Covers
}

// The end of a local, whatever it holds.
@(private)
end_local :: proc(m: Moves, id: Local_Id, inout state: Bits) { for i in m.of[id] { if !m.leaves[i].deref { unset(inout state, i) } } }

// Applies one access to the set of leaves that hold a value.
@(private)
apply_access :: proc(m: Moves, body: Body, a: Access, inout state: Bits) {
	if a.place.local == GLOBAL { return }
	#partial switch a.kind {
	case .Move, .Drop, .Dead: for i in m.of[a.place.local] { if relate(m, body, m.leaves[i], a.place) == .Covers { unset(inout state, i) } }
	case .Write: for i in m.of[a.place.local] { if relate(m, body, m.leaves[i], a.place) == .Covers { set(inout state, i) } }
	}
}

// The leaves that hold a value at the start and at the end of each block: those that do on every path there. On paths where
// one does but others disagree, it is dropped on the way to the join, so no drop flags exist at run time.
@(private)
Flow :: struct {
	entry, exit: [dynamic]Bits,
	source:      [dynamic]Block_Id, // for `split_ways`: the block that one is a copy of, or itself
}

@(private)
find_leaves :: proc(c: Checker, body: Body) -> Moves {
	m := Moves{of = make([dynamic][dynamic]int, len(body.locals)), reported = make([dynamic]bool, len(body.locals))}
	for l, i in body.locals {
		if kind_of(c, l.type) == .Ref {
			if l.param && l.mode == .Inout { add_leaves(c, inout m, Leaf{local = Local_Id(i), deref = true}, c.types.all[l.type].elem) }
		} else { add_leaves(c, inout m, Leaf{local = Local_Id(i)}, l.type) }
	}
	m.reachable = reachable_blocks(body)
	m.preds = predecessors(body, m.reachable[:])
	m.order = forward_order(body, 0, Block_Id(len(body.blocks)))
	return m
}

// What holds a value after the statements of a block.
@(private)
flow_block :: proc(m: Moves, body: Body, block: Block_Id, inout state: Bits) {
	acc: [dynamic]Access
	for s in body.blocks[block].stmts {
		if s.kind == .Leave {
			for k in 0..<int(s.args.count) { end_local(m, cleanup_at(body, s.args, k).local, inout state) }
			continue
		}
		accesses_of(body, s, inout acc)
		for a in acc { apply_access(m, body, a, inout state) }
	}
}

@(private)
flow_moves :: proc(m: Moves, body: Body) -> Flow {
	f: Flow
	for i in 0..<len(body.blocks) {
		append(inout f.entry, make_bits(len(m.leaves), i != 0))
		append(inout f.exit, make_bits(len(m.leaves), true))
	}
	for l, i in m.leaves { if body.locals[l.local].param { set(inout f.entry[0], i) } }
	for changed := true; changed; {
		changed = false
		for i in m.order {
			for p in m.preds[i] { if intersect(inout f.entry[i], f.exit[p]) { changed = true } }
			state := clone(f.entry[i])
			flow_block(m, body, i, inout state)
			if intersect(inout f.exit[i], state) { changed = true }
		}
	}
	return f
}

// Returns false if deferred code would have to be repeated too often.
@(private)
check_moves :: proc(c: Checker, inout found: Sink, inout body: Body) -> bool {
	m := find_leaves(c, body)
	f := flow_moves(m, body)
	if split_ways(inout m, inout body, inout f) {
		if body.copies > MAX_COPIES { return false }
		m, f = Moves{}, Flow{} // they are the largest there is, so never have them twice
		m = find_leaves(c, body)
		f = flow_moves(m, body)
	}
	n := len(body.blocks)
	acc: [dynamic]Access
	for i in 0..<n {
		if !m.reachable[i] { continue }
		state := clone(f.entry[i])
		count := len(body.blocks[i].stmts)
		stmts := make([dynamic]Stmt, 0, count)
		for j in 0..<count {
			s := body.blocks[i].stmts[j]
			if s.kind == .Leave { elaborate_leave(m, inout body, s, inout state, inout stmts); continue }
			accesses_of(body, s, inout acc)
			for a in acc {
				check_access(c, inout found, inout m, body, a, state, Block_Id(i), j)
				if a.kind == .Drop { elaborate_drop(m, inout body, s, state, inout stmts) }
				apply_access(m, body, a, inout state)
			}
			if s.kind != .Drop { append(inout stmts, s) }
		}
		body.blocks[i].stmts = stmts
		if body.blocks[i].term.kind == .Return { check_returned(c, inout found, inout m, inout body, state, Block_Id(i), len(body.blocks[i].stmts)) }
	}
	insert_edge_drops(m, inout body, f.entry[:], f.exit[:])
	return true
}

@(private)
elaborate_drop :: proc(m: Moves, inout body: Body, s: Stmt, state: Bits, inout out: [dynamic]Stmt) {
	if s.place.local == GLOBAL { append(inout out, s); return }
	total, held := 0, 0
	for i in m.of[s.place.local] {
		if m.leaves[i].plain || relate(m, body, m.leaves[i], s.place) != .Covers { continue }
		total += 1
		if has(state, i) { held += 1 }
	}
	// Without leaves of its own the place is an element or payload; its owner was checked to be whole.
	if held == total { append(inout out, s); return }
	for i in m.of[s.place.local] {
		if !m.leaves[i].plain && relate(m, body, m.leaves[i], s.place) == .Covers && has(state, i) {
			d := s
			d.place = leaf_place(m, inout body, m.leaves[i])
			append(inout out, d)
		}
	}
}

// Of what is cleaned up, only what still holds a value is destroyed. If that is some of its fields, each gets a statement.
@(private)
elaborate_leave :: proc(m: Moves, inout body: Body, s: Stmt, inout state: Bits, inout out: [dynamic]Stmt) {
	first := int(s.args.first)
	end := first + int(s.args.count)
	for k in first..<end {
		x := cleanup_at(body, s.args, k-int(s.args.first))
		id := x.local
		if x.drop {
			total, held := 0, 0
			for i in m.of[id] {
				if m.leaves[i].plain || m.leaves[i].deref { continue }
				total += 1
				if has(state, i) { held += 1 }
			}
			if held < total { body.cleanups[k] -= 1 }
			if held > 0 && held < total {
				if k > first { append(inout out, part_of(s, first, k)) }
				first = k
				for i in m.of[id] {
					if m.leaves[i].plain || m.leaves[i].deref || !has(state, i) { continue }
					append(inout out, Stmt{kind = .Drop, place = leaf_place(m, inout body, m.leaves[i]), span = s.span})
				}
			}
		}
		end_local(m, id, inout state)
	}
	append(inout out, part_of(s, first, end))
}

// A statement for some of the cleanups of `s`.
@(private)
part_of :: proc(s: Stmt, from, to: int) -> Stmt {
	out := s
	out.args = List{u32(from), u32(to-from)}
	return out
}

@(private)
leaf_place :: proc(m: Moves, inout body: Body, l: Leaf) -> Place {
	first := u32(len(body.projs))
	if l.deref { append(inout body.projs, Proj{kind = .Deref}) }
	for i in 0..<int(l.path.count) { append(inout body.projs, Proj{kind = .Field, index = m.paths[int(l.path.first)+i]}) }
	return Place{local = l.local, proj = List{first, u32(len(body.projs))-first}}
}

@(private)
insert_edge_drops :: proc(m: Moves, inout body: Body, entry, exit: []Bits) {
	if len(m.leaves) == 0 { return }
	for i in 0..<len(entry) {
		if !m.reachable[i] { continue }
		for p in m.preds[i] {
			at := Block_Id(-1)
			lost := clone(exit[p])
			for w, k in entry[i] { lost[k] &~= w }
			for k := next_bit(lost, 0); k >= 0 && k < len(m.leaves); k = next_bit(lost, k+1) {
				l := m.leaves[k]
				if l.plain { continue }
				if at < 0 { at = split_edge(inout body, p, Block_Id(i)) }
				span := body.blocks[p].term.span
				if span.file == "" { span = body.locals[l.local].span }
				place := leaf_place(m, inout body, l)
				append(inout body.blocks[at].stmts, Stmt{kind = .Drop, place = place, span = span, edge = true})
			}
		}
	}
}

// The block where code runs only on the way from `from` to `to`.
@(private)
split_edge :: proc(inout body: Body, from, to: Block_Id) -> Block_Id {
	targets := body.blocks[from].term.targets
	if targets.count == 1 { return from }
	at := Block_Id(len(body.blocks))
	only := keep_targets(inout body, {to})
	append(inout body.blocks, Basic_Block{term = Terminator{kind = .Goto, targets = only}, from = from, to = to, split = true})
	for i in int(targets.first)..<int(targets.first+targets.count) { if body.targets[i] == to { body.targets[i] = at } }
	return at
}

@(private)
check_access :: proc(c: Checker, inout found: Sink, inout m: Moves, body: Body, a: Access, state: Bits, block: Block_Id, index: int) {
	if a.kind == .Dead { return }
	if a.kind == .Move && !is_movable(c, body, a.place) {
		if a.place.local == GLOBAL || !m.reported[a.place.local] {
			if a.place.local != GLOBAL { m.reported[a.place.local] = true }
			d := error(inout found, "E0507", a.span, fmt.aprintf("cannot move out of %s", describe(c, body, a.place)), "would leave a hole in a value owned by someone else")
			label(d, inout found, declared(c, body, a.place), "owner declared here" if !is_indirect(c, body, a.place) else "borrowed here")
			help(d, inout found, "take the element out with `pop`, borrow it with `in`, or copy it with `clone`")
		}
		return
	}
	if a.place.local == GLOBAL { return }
	for i in m.of[a.place.local] {
		if has(state, i) { continue }
		switch relate(m, body, m.leaves[i], a.place) {
		case .None:   continue
		case .Covers: if a.kind == .Write || a.kind == .Drop { continue }
		case .Inside:
		}
		report_moved(c, inout found, inout m, body, a, i, block, index)
		return
	}
}

// Only locals, their fields, and what an `inout` parameter lends can give up ownership.
@(private)
is_movable :: proc(c: Checker, body: Body, p: Place) -> bool {
	if p.local == GLOBAL { return false }
	l := body.locals[p.local]
	for i in 0..<int(p.proj.count) {
		kind := proj_at(body, p, i).kind
		if kind == .Deref && i == 0 && kind_of(c, l.type) == .Ref && l.param && l.mode == .Inout { continue }
		if kind != .Field { return false }
	}
	return true
}

@(private)
Move_Site :: struct {
	span:  Span,
	place: Place,
	found: bool,
	held:  bool, // on some other path the value is still there
	block: Block_Id,
	same:  bool, // it is the very access that fails: the loop came around
}

// Walks backwards from an access to the moves that emptied `leaf`.
@(private)
find_move :: proc(m: Moves, body: Body, leaf: int, block: Block_Id, index: int) -> Move_Site {
	Item :: struct { block: Block_Id, index: int }
	site: Move_Site
	seen := make([dynamic]bool, len(body.blocks))
	queue: [dynamic]Item
	append(inout queue, Item{block, index})
	acc: [dynamic]Access
	for q := 0; q < len(queue); q += 1 {
		it := queue[q]
		stopped := false
		scan: for j := it.index - 1; j >= 0; j -= 1 {
			if j >= len(body.blocks[it.block].stmts) { continue }
			accesses_of(body, body.blocks[it.block].stmts[j], inout acc)
			for k := len(acc) - 1; k >= 0; k -= 1 {
				a := acc[k]
				if a.place.local != m.leaves[leaf].local || relate(m, body, m.leaves[leaf], a.place) != .Covers { continue }
				#partial switch a.kind {
				case .Move:
					if !site.found { site = Move_Site{a.span, a.place, true, site.held, it.block, it.block == block && j == index} }
					stopped = true
					break scan
				case .Write:
					site.held = true
					stopped = true
					break scan
				}
			}
		}
		if stopped { continue }
		if it.block == 0 && body.locals[m.leaves[leaf].local].param { site.held = true }
		for p in m.preds[it.block] {
			if seen[p] { continue }
			seen[p] = true
			append(inout queue, Item{p, len(body.blocks[p].stmts)})
		}
	}
	return site
}

// Whether control can come from the end of `from` back to `to`.
@(private)
leads_to :: proc(body: Body, from, to: Block_Id) -> bool {
	seen := make([dynamic]bool, len(body.blocks))
	queue: [dynamic]Block_Id
	append(inout queue, from)
	for q := 0; q < len(queue); q += 1 {
		term := body.blocks[queue[q]].term
		for i in 0..<int(term.targets.count) {
			t := target_at(body, term, i)
			if t == to { return true }
			if !seen[t] { seen[t] = true; append(inout queue, t) }
		}
	}
	return false
}

@(private)
report_moved :: proc(c: Checker, inout found: Sink, inout m: Moves, body: Body, a: Access, leaf: int, block: Block_Id, index: int) {
	if m.reported[a.place.local] { return }
	m.reported[a.place.local] = true
	site := find_move(m, body, leaf, block, index)
	name := describe(c, body, a.place)
	type := body.locals[a.place.local].type
	partial := site.found && site.place.proj.count > a.place.proj.count
	previous := site.found && (site.same || a.span.start <= site.span.start && leads_to(body, block, site.block))
	again := previous && site.span.file == a.span.file && site.span.start == a.span.start && site.span.end == a.span.end
	verb := "moved" if a.kind == .Move else "borrowed" if a.kind == .Borrow || a.kind == .Borrow_Mut else "used"
	d: Diag_Id
	moved_text: String = "value moved here"
	switch {
	case partial:
		d = error(inout found, "E0381", a.span, fmt.aprintf("use of partially moved struct: %s", name), fmt.aprintf("%s here after a part of it was moved", verb))
		moved_text = fmt.aprintf("%s moved here", describe(c, body, site.place))
	case previous:
		d = error(inout found, "E0382", a.span, fmt.aprintf("use of moved value: %s", name), fmt.aprintf("value moved in previous iteration of loop, %s again here", verb))
	case site.held:
		d = error(inout found, "E0382", a.span, fmt.aprintf("use of possibly moved value: %s", name), fmt.aprintf("value %s here, but possibly moved in branch", verb))
		moved_text = "value moved here, on one of the paths"
	case:
		d = error(inout found, "E0382", a.span, fmt.aprintf("use of moved value: %s", name), fmt.aprintf("value %s here after move", verb))
	}
	if site.found && !again { label(d, inout found, site.span, sink moved_text) }
	label(d, inout found, declared(c, body, a.place), fmt.aprintf("declared here; `%s` is owned, so passing it on moves it", type_name(c, c.types.all[type].elem if kind_of(c, type) == .Ref else type)))
	if partial { help(d, inout found, "assign a new value to the moved field first, or move the whole struct") } else { help(d, inout found, "borrow with `in` or `inout` instead of moving, or pass a `clone`") }
}

// Whatever an `inout` parameter lent out has to be there again when the caller looks.
@(private)
check_returned :: proc(c: Checker, inout found: Sink, inout m: Moves, inout body: Body, state: Bits, block: Block_Id, index: int) {
	for i in 0..<len(m.leaves) {
		l := m.leaves[i]
		if !l.deref || has(state, i) || m.reported[l.local] { continue }
		m.reported[l.local] = true
		site := find_move(m, body, i, block, index)
		p := leaf_place(m, inout body, l)
		d := error(inout found, "E0381", site.span, fmt.aprintf("%s is moved out of an `inout` parameter and not replaced", describe(c, body, p)), "value moved here")
		label(d, inout found, declared(c, body, p), "the caller still owns this value after the call")
		help(d, inout found, "assign a new value before returning, or take the parameter as `sink`")
	}
}
