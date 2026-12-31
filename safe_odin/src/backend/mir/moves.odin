package mir

import "core:fmt"

// A leaf is the smallest part of an owning local that is tracked on its own: a struct is split into its
// fields, everything else is one leaf. A plain leaf owns nothing, so it is never dropped, but once it
// moved away with the struct around it, it is gone all the same.
@(private)
Leaf :: struct {
	local: Local_Id,
	deref: bool, // of an `inout` parameter: what the caller lent
	path:  []int,
	plain: bool,
}

@(private)
Moves :: struct {
	sink:      ^Sink,
	body:      ^Body,
	leaves:    [dynamic]Leaf,
	of:        [][dynamic]int, // leaves of each local
	reachable: []bool,
	preds:     [][dynamic]Block_Id,
	reported:  []bool,
}

@(private)
add_leaves :: proc(m: ^Moves, l: Leaf, t: ^Type) {
	if !needs_drop(t) {
		if len(l.path) == 0 { return }
		plain := l
		plain.plain = true
		append(&m.of[l.local], len(m.leaves))
		append(&m.leaves, plain)
		return
	}
	if t.kind == .Struct || t.kind == .Tuple {
		for f, i in t.fields {
			path := make([]int, len(l.path)+1)
			copy(path, l.path)
			path[len(l.path)] = i
			add_leaves(m, {local = l.local, deref = l.deref, path = path}, f.type)
		}
		return
	}
	append(&m.of[l.local], len(m.leaves))
	append(&m.leaves, l)
}

@(private)
predecessors :: proc(body: ^Body, reachable: []bool) -> [][dynamic]Block_Id {
	preds := make([][dynamic]Block_Id, len(body.blocks))
	for b, i in body.blocks {
		if !reachable[i] { continue }
		next: for t, j in b.term.targets {
			for u in b.term.targets[:j] { if u == t { continue next } }
			append(&preds[t], Block_Id(i))
		}
	}
	return preds
}

@(private)
Relation :: enum { None, Covers, Inside } // the place covers the leaf, or lies strictly inside of it

@(private)
relate :: proc(l: Leaf, p: Place) -> Relation {
	proj := p.proj
	if l.deref {
		if len(proj) == 0 { return .None } // the reference itself
		proj = proj[1:]
	}
	for q, i in proj {
		if i == len(l.path) { return .Inside }
		if q.kind != .Field || q.index != l.path[i] { return .None }
	}
	return .Covers
}

// Applies one access to the set of leaves that hold a value.
@(private)
apply_access :: proc(m: ^Moves, a: Access, state: Bits) {
	if a.place.local == GLOBAL { return }
	#partial switch a.kind {
	case .Move, .Drop, .Dead: for i in m.of[a.place.local] { if relate(m.leaves[i], a.place) == .Covers { unset(state, i) } }
	case .Write:              for i in m.of[a.place.local] { if relate(m.leaves[i], a.place) == .Covers { set(state, i) } }
	}
}

@(private)
check_moves :: proc(sink: ^Sink, body: ^Body) {
	m := Moves{sink = sink, body = body, of = make([][dynamic]int, len(body.locals)), reported = make([]bool, len(body.locals))}
	for l, i in body.locals {
		if l.type.kind == .Ref {
			if l.param && l.mode == .Inout { add_leaves(&m, {local = Local_Id(i), deref = true}, l.type.elem) }
		} else { add_leaves(&m, {local = Local_Id(i)}, l.type) }
	}
	m.reachable = reachable_blocks(body)
	m.preds = predecessors(body, m.reachable)
	n := len(body.blocks)

	// A leaf holds a value at a point only if it does on every path there. On paths where it does but
	// others disagree, it is dropped on the way to the join, so no drop flags exist at run time.
	entry, exit := make([]Bits, n), make([]Bits, n)
	for i in 0..<n { entry[i], exit[i] = make_bits(len(m.leaves), true), make_bits(len(m.leaves), true) }
	for &w in entry[0] { w = 0 }
	for l, i in m.leaves { if body.locals[l.local].param { set(entry[0], i) } }
	acc := make([dynamic]Access)
	for changed := true; changed; {
		changed = false
		for b, i in body.blocks {
			if !m.reachable[i] { continue }
			for p in m.preds[i] { if intersect(entry[i], exit[p]) { changed = true } }
			state := make_bits(len(m.leaves))
			copy(state, entry[i])
			for s in b.stmts {
				accesses_of(s, &acc)
				for a in acc { apply_access(&m, a, state) }
			}
			if intersect(exit[i], state) { changed = true }
		}
	}

	for i in 0..<n {
		if !m.reachable[i] { continue }
		state := make_bits(len(m.leaves))
		copy(state, entry[i])
		old := body.blocks[i].stmts
		stmts := make([dynamic]Stmt, 0, len(old))
		for s, j in old {
			accesses_of(s, &acc)
			for a in acc {
				check_access(&m, a, state, Block_Id(i), j)
				if a.kind == .Drop { elaborate_drop(&m, s, state, &stmts) }
				apply_access(&m, a, state)
			}
			if s.kind != .Drop { append(&stmts, s) }
		}
		body.blocks[i].stmts = stmts
		if body.blocks[i].term.kind == .Return { check_returned(&m, state, Block_Id(i), len(old)) }
	}
	insert_edge_drops(&m, entry, exit)
}

@(private)
elaborate_drop :: proc(m: ^Moves, s: Stmt, state: Bits, out: ^[dynamic]Stmt) {
	if s.place.local == GLOBAL { append(out, s); return }
	total, held := 0, 0
	for i in m.of[s.place.local] {
		if m.leaves[i].plain || relate(m.leaves[i], s.place) != .Covers { continue }
		total += 1
		if has(state, i) { held += 1 }
	}
	// Without leaves of its own the place is an element or payload; its owner was checked to be whole.
	if held == total { append(out, s); return }
	for i in m.of[s.place.local] {
		if !m.leaves[i].plain && relate(m.leaves[i], s.place) == .Covers && has(state, i) {
			d := s
			d.place = leaf_place(m.leaves[i])
			append(out, d)
		}
	}
}

@(private)
leaf_place :: proc(l: Leaf) -> Place {
	p := place_of(l.local)
	if l.deref { p = extend(p, {kind = .Deref}) }
	for f in l.path { p = extend(p, {kind = .Field, index = f}) }
	return p
}

@(private)
insert_edge_drops :: proc(m: ^Moves, entry, exit: []Bits) {
	if len(m.leaves) == 0 { return }
	for i in 0..<len(entry) {
		if !m.reachable[i] { continue }
		for p in m.preds[i] {
			at := Block_Id(-1)
			for l, k in m.leaves {
				if l.plain || !has(exit[p], k) || has(entry[i], k) { continue }
				if at < 0 { at = split_edge(m.body, p, Block_Id(i)) }
				span := m.body.blocks[p].term.span
				if span.file == "" { span = m.body.locals[l.local].span }
				append(&m.body.blocks[at].stmts, Stmt{kind = .Drop, place = leaf_place(l), span = span, edge = true})
			}
		}
	}
}

// The block where code runs only on the way from `from` to `to`.
@(private)
split_edge :: proc(body: ^Body, from, to: Block_Id) -> Block_Id {
	if len(body.blocks[from].term.targets) == 1 { return from }
	targets := make([]Block_Id, 1)
	targets[0] = to
	append(&body.blocks, Basic_Block{term = {kind = .Goto, targets = targets}, from = from, to = to, split = true})
	at := Block_Id(len(body.blocks)-1)
	for &t in body.blocks[from].term.targets { if t == to { t = at } }
	return at
}

@(private)
check_access :: proc(m: ^Moves, a: Access, state: Bits, block: Block_Id, index: int) {
	if a.kind == .Dead { return }
	if a.kind == .Move && !is_movable(m.body, a.place) {
		if a.place.local == GLOBAL || !m.reported[a.place.local] {
			if a.place.local != GLOBAL { m.reported[a.place.local] = true }
			d := error(m.sink, "E0507", a.span, fmt.aprintf("cannot move out of %s", describe(m.body, a.place)), "would leave a hole in a value owned by someone else")
			label(d, m.sink, declared(m.body, a.place), "owner declared here" if !is_indirect(root_type(m.body, a.place), a.place.proj) else "borrowed here")
			help(d, m.sink, "take the element out with `pop`, borrow it with `in`, or copy it with `clone`")
		}
		return
	}
	if a.place.local == GLOBAL { return }
	for i in m.of[a.place.local] {
		if has(state, i) { continue }
		switch relate(m.leaves[i], a.place) {
		case .None: continue
		case .Covers: if a.kind == .Write || a.kind == .Drop { continue }
		case .Inside:
		}
		report_moved(m, a, i, block, index)
		return
	}
}

// Only locals, their fields, and what an `inout` parameter lends can give up ownership.
@(private)
is_movable :: proc(body: ^Body, p: Place) -> bool {
	if p.local == GLOBAL { return false }
	l := body.locals[p.local]
	for proj, i in p.proj {
		if proj.kind == .Deref && i == 0 && l.type.kind == .Ref && l.param && l.mode == .Inout { continue }
		if proj.kind != .Field { return false }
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
find_move :: proc(m: ^Moves, leaf: int, block: Block_Id, index: int) -> (site: Move_Site) {
	Item :: struct { block: Block_Id, index: int }
	seen := make([]bool, len(m.body.blocks))
	queue := make([dynamic]Item)
	append(&queue, Item{block, index})
	acc := make([dynamic]Access)
	for q := 0; q < len(queue); q += 1 {
		it := queue[q]
		stopped := false
		scan: for j := it.index-1; j >= 0; j -= 1 {
			if j >= len(m.body.blocks[it.block].stmts) { continue }
			accesses_of(m.body.blocks[it.block].stmts[j], &acc)
			#reverse for a in acc {
				if a.place.local != m.leaves[leaf].local || relate(m.leaves[leaf], a.place) != .Covers { continue }
				#partial switch a.kind {
				case .Move:
					if !site.found { site.span, site.place, site.found, site.block, site.same = a.span, a.place, true, it.block, it.block == block && j == index }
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
		if it.block == 0 && m.body.locals[m.leaves[leaf].local].param { site.held = true }
		for p in m.preds[it.block] {
			if seen[p] { continue }
			seen[p] = true
			append(&queue, Item{p, len(m.body.blocks[p].stmts)})
		}
	}
	return
}

// Whether control can come from the end of `from` back to `to`.
@(private)
leads_to :: proc(body: ^Body, from, to: Block_Id) -> bool {
	seen := make([]bool, len(body.blocks))
	queue := make([dynamic]Block_Id)
	append(&queue, from)
	for q := 0; q < len(queue); q += 1 {
		for t in body.blocks[queue[q]].term.targets {
			if t == to { return true }
			if !seen[t] { seen[t] = true; append(&queue, t) }
		}
	}
	return false
}

@(private)
report_moved :: proc(m: ^Moves, a: Access, leaf: int, block: Block_Id, index: int) {
	if m.reported[a.place.local] { return }
	m.reported[a.place.local] = true
	site := find_move(m, leaf, block, index)
	name := describe(m.body, a.place)
	l := m.body.locals[a.place.local]
	partial := site.found && len(site.place.proj) > len(a.place.proj)
	previous := site.found && (site.same || a.span.start <= site.span.start && leads_to(m.body, block, site.block))
	verb := "moved" if a.kind == .Move else "borrowed" if a.kind == .Borrow || a.kind == .Borrow_Mut else "used"
	d: Diag_Id
	moved_text := "value moved here"
	switch {
	case partial:
		d = error(m.sink, "E0381", a.span, fmt.aprintf("use of partially moved struct: %s", name), fmt.aprintf("%s here after a part of it was moved", verb))
		moved_text = fmt.aprintf("%s moved here", describe(m.body, site.place))
	case previous:
		d = error(m.sink, "E0382", a.span, fmt.aprintf("use of moved value: %s", name), fmt.aprintf("value moved in previous iteration of loop, %s again here", verb))
	case site.held:
		d = error(m.sink, "E0382", a.span, fmt.aprintf("use of possibly moved value: %s", name), fmt.aprintf("value %s here, but possibly moved in branch", verb))
		moved_text = "value moved here, on one of the paths"
	case:
		d = error(m.sink, "E0382", a.span, fmt.aprintf("use of moved value: %s", name), fmt.aprintf("value %s here after move", verb))
	}
	if site.found && !(previous && site.span == a.span) { label(d, m.sink, site.span, moved_text) }
	label(d, m.sink, declared(m.body, a.place), fmt.aprintf("declared here; `%s` is owned, so passing it on moves it", l.type.elem.name if l.type.kind == .Ref else l.type.name))
	if partial { help(d, m.sink, "assign a new value to the moved field first, or move the whole struct") } else { help(d, m.sink, "borrow with `in` or `inout` instead of moving, or pass a `clone`") }
}

// Whatever an `inout` parameter lent out has to be there again when the caller looks.
@(private)
check_returned :: proc(m: ^Moves, state: Bits, block: Block_Id, index: int) {
	for l, i in m.leaves {
		if !l.deref || has(state, i) || m.reported[l.local] { continue }
		m.reported[l.local] = true
		site := find_move(m, i, block, index)
		p := leaf_place(l)
		d := error(m.sink, "E0381", site.span, fmt.aprintf("%s is moved out of an `inout` parameter and not replaced", describe(m.body, p)), "value moved here")
		label(d, m.sink, declared(m.body, p), "the caller still owns this value after the call")
		help(d, m.sink, "assign a new value before returning, or take the parameter as `sink`")
	}
}
