// Ways out of a scope that go to the same place share the deferred code they run on the way there: see `leave`.
// That must not be noticed. What one way has moved elsewhere and another still owns would have to be destroyed before
// the shared code instead of after it, where a thread is waited for, or where `unsafe` code still has a pointer. So only
// those ways stay together that own the same, and the others get a copy. The analyses then find what they would find with a
// copy for every way out.
package mir

// The code of one `defer` on the way to one place, with the cleanup up to the next one.
@(private)
Region :: struct {
	number:      int,      // of the `defer`, or 0 for the return of the results. The way goes from higher to lower ones
	depth:       int,      // in how many others it lies
	inner:       int,      // how many lie in it. They follow it in the list
	first, end:  Block_Id, // entered at the first one only
	local, last: Local_Id, // what is declared in there, from `local` up to but not including `last`
}

// Deferred code may be copied into as many blocks in one procedure.
@(private)
MAX_COPIES :: 1 << 19

// Returns whether there are new blocks now, so that what `m` and `f` say has to be found out anew.
@(private)
split_ways :: proc(inout m: Moves, inout body: Body, inout f: Flow) -> bool {
	if len(body.regions) == 0 || len(m.leaves) == 0 { return false }
	owned := make_bits(len(m.leaves))
	for l, i in m.leaves { if !l.plain { set(inout owned, i) } }
	for i in 0..<len(body.blocks) { append(inout f.source, Block_Id(i)) }
	before := len(body.blocks)
	// Copies of what lies deeper are only made with what is around it, so they are there when it is their turn.
	deepest := 0
	for r in body.regions { deepest = max(deepest, r.depth) }
	for depth in 0..=deepest {
		at: map[int][dynamic]int
		highest := 0
		for r, i in body.regions {
			if r.depth != depth { continue }
			highest = max(highest, r.number)
			if r.number not_in at { at[r.number] = {} }
			append(inout at[r.number], i)
		}
		numbers: [dynamic]int
		for n in 0..=highest { if n in at { append(inout numbers, n) } }
		for k := len(numbers) - 1; k >= 0; k -= 1 {
			for i in at[numbers[k]] {
				split_region(inout m, inout body, inout f, owned, i)
				if body.copies > MAX_COPIES { return true }
			}
		}
	}
	return len(body.blocks) > before
}

@(private="file")
Way :: struct { owns: Bits, hash: u64, from: [dynamic]Block_Id }

@(private="file")
split_region :: proc(inout m: Moves, inout body: Body, inout f: Flow, owned: Bits, index: int) {
	r := body.regions[index]
	ways: [dynamic]Way
	next: for p in m.preds[r.first] {
		owns := clone(f.exit[p])
		hash := u64(14695981039346656037)
		for w, i in owned {
			owns[i] &= w
			hash = (hash ~ u64(owns[i])) * 1099511628211
			hash ~= hash >> 29
		}
		for i in 0..<len(ways) {
			if ways[i].hash != hash || !is_same(ways[i].owns, owns) { continue }
			append(inout ways[i].from, p)
			continue next
		}
		append(inout ways, Way{owns = sink owns, hash = hash})
		append(inout ways[len(ways)-1].from, p)
	}
	if len(ways) == 0 { return }
	span := body.blocks[ways[0].from[0]].term.span
	stamp_region(inout body, r.first, r.end, r.number == 0, span)
	if len(ways) == 1 { return }
	for i in 1..<len(ways) {
		body.copies += int(r.end - r.first)
		if body.copies > MAX_COPIES { return }
		start := copy_region(inout m, inout body, inout f, index)
		m.preds[start] = clone(ways[i].from)
		for p in ways[i].from {
			t := body.blocks[p].term.targets
			for j in int(t.first)..<int(t.first+t.count) { if body.targets[j] == r.first { body.targets[j] = start } }
		}
		span = body.blocks[ways[i].from[0]].term.span
		stamp_region(inout body, start, start+(r.end-r.first), r.number == 0, span)
		flow_region(m, body, inout f, start, start+(r.end-r.first))
	}
	m.preds[r.first] = clone(ways[0].from)
	flow_region(m, body, inout f, r.first, r.end)
}

// Errors in what is returned are reported at a `return` that leads there. Those that share a way are all right or all wrong.
@(private="file")
stamp_region :: proc(inout body: Body, first, end: Block_Id, returns: bool, span: Span) {
	if span.file == "" { return }
	if !returns {
		for i in first..<end {
			t := body.blocks[i].term
			if t.kind == .Goto && (target_at(body, t, 0) < first || target_at(body, t, 0) >= end) { body.blocks[i].term.span = span }
		}
		return
	}
	body.blocks[first].term.span = span
	for i in 0..<len(body.blocks[first].stmts) {
		s := body.blocks[first].stmts[i]
		if s.kind != .Assign { continue }
		body.blocks[first].stmts[i].span, body.blocks[first].stmts[i].value.a.span = span, span
		for j in int(s.value.ops.first)..<int(s.value.ops.first+s.value.ops.count) { body.operands[j].span = span }
	}
}

// What is owned within a region, now that fewer ways lead there.
@(private="file")
flow_region :: proc(m: Moves, body: Body, inout f: Flow, first, end: Block_Id) {
	for i in first..<end {
		for j in 0..<len(f.entry[i]) { f.entry[i][j], f.exit[i][j] = max(u64), max(u64) }
	}
	order := forward_order(body, first, end)
	for changed := true; changed; {
		changed = false
		for i in order {
			for p in m.preds[i] { if intersect(inout f.entry[i], f.exit[p]) { changed = true } }
			state := clone(f.entry[i])
			flow_block(m, body, f.source[i], inout state)
			if intersect(inout f.exit[i], state) { changed = true }
		}
	}
}

// Appends a copy of the region and of all that lie in it, and returns where it starts.
@(private="file")
copy_region :: proc(inout m: Moves, inout body: Body, inout f: Flow, index: int) -> Block_Id {
	r := body.regions[index]
	start := Block_Id(len(body.blocks))
	k := Copier{r.local, r.last, len(body.locals)-int(r.local)}
	shift := start - r.first
	for l in r.local..<r.last {
		x := body.locals[l]
		append(inout body.locals, x)
	}
	for i in r.first..<r.end {
		copied: Basic_Block
		for j in 0..<len(body.blocks[i].stmts) {
			s := body.blocks[i].stmts[j]
			append(inout copied.stmts, copy_stmt(k, inout body, s))
		}
		t := body.blocks[i].term
		t.cond = copy_operand(k, inout body, t.cond)
		targets := List{u32(len(body.targets)), t.targets.count}
		for j in 0..<int(t.targets.count) {
			to := target_at(body, t, j)
			inside := to >= r.first && to < r.end
			append(inout body.targets, to+shift if inside else to)
			if !inside && m.reachable[i] { append(inout m.preds[to], i+shift) }
		}
		t.targets = targets
		copied.term = t
		append(inout body.blocks, sink copied)
		preds: [dynamic]Block_Id
		for p in m.preds[i] { append(inout preds, p+shift) } // those of the first one are set by the caller
		append(inout m.preds, sink preds)
		reachable, source := m.reachable[i], f.source[i]
		append(inout m.reachable, reachable)
		append(inout f.source, source)
		entry, exit := clone(f.entry[i]), clone(f.exit[i])
		append(inout f.entry, sink entry)
		append(inout f.exit, sink exit)
	}
	for i in index+1..=index+r.inner {
		x := body.regions[i]
		append(inout body.regions, Region{x.number, x.depth, x.inner, x.first+shift, x.end+shift, moved(k, x.local), moved(k, x.last)})
	}
	return start
}

// Gives the locals from `local` up to `last` other numbers.
@(private="file")
Copier :: struct { local, last: Local_Id, shift: int }

@(private="file")
moved :: proc(k: Copier, l: Local_Id) -> Local_Id { return l + Local_Id(k.shift) }

@(private="file")
copy_local :: proc(k: Copier, l: Local_Id) -> Local_Id { return moved(k, l) if l >= k.local && l < k.last else l }

@(private="file")
copy_place :: proc(k: Copier, inout body: Body, p: Place) -> Place {
	out := p
	out.local = copy_local(k, p.local)
	same := true
	for i in 0..<int(p.proj.count) {
		l := proj_at(body, p, i).local
		if copy_local(k, l) != l { same = false }
	}
	if same { return out }
	out.proj.first = u32(len(body.projs))
	for i in 0..<int(p.proj.count) {
		q := proj_at(body, p, i)
		q.local = copy_local(k, q.local)
		append(inout body.projs, q)
	}
	return out
}

@(private="file")
copy_operand :: proc(k: Copier, inout body: Body, o: Operand) -> Operand {
	out := o
	out.place = copy_place(k, inout body, o.place)
	return out
}

@(private="file")
copy_operands :: proc(k: Copier, inout body: Body, l: List) -> List {
	first := u32(len(body.operands))
	for i in int(l.first)..<int(l.first+l.count) {
		old := body.operands[i]
		o := copy_operand(k, inout body, old)
		append(inout body.operands, o)
	}
	return List{first, l.count}
}

@(private="file")
copy_stmt :: proc(k: Copier, inout body: Body, s: Stmt) -> Stmt {
	out := s
	out.place = copy_place(k, inout body, s.place)
	if s.kind == .Leave {
		// Even with the same locals, for what is dropped can differ.
		out.args.first = u32(len(body.cleanups))
		for i in 0..<int(s.args.count) {
			x := cleanup_at(body, s.args, i)
			append(inout body.cleanups, u32(copy_local(k, x.local))*2+(1 if x.drop else 0))
		}
		return out
	}
	out.value.place = copy_place(k, inout body, s.value.place)
	out.value.a = copy_operand(k, inout body, s.value.a)
	out.value.b = copy_operand(k, inout body, s.value.b)
	out.value.ops = copy_operands(k, inout body, s.value.ops)
	out.callee = copy_operand(k, inout body, s.callee)
	out.args = copy_operands(k, inout body, s.args)
	out.keep.first = u32(len(body.kept))
	for i in int(s.keep.first)..<int(s.keep.first+s.keep.count) {
		l := copy_local(k, body.kept[i])
		append(inout body.kept, l)
	}
	return out
}
