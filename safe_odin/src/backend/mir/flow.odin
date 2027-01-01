package mir

// The reachable blocks, each one before those it leads to, except where a loop comes around.
@(private)
forward_order :: proc(body: Body) -> [dynamic]Block_Id {
	Visit :: struct { block: Block_Id, next: int }
	seen := make([dynamic]bool, len(body.blocks))
	done: [dynamic]Block_Id
	work: [dynamic]Visit
	append(inout work, Visit{})
	seen[0] = true
	for len(work) > 0 {
		at := len(work) - 1
		v := work[at]
		term := body.blocks[v.block].term
		if v.next == int(term.targets.count) {
			append(inout done, v.block)
			pop(inout work)
			continue
		}
		work[at].next += 1
		t := target_at(body, term, v.next)
		if !seen[t] { seen[t] = true; append(inout work, Visit{t, 0}) }
	}
	for i in 0..<len(done)/2 {
		b := done[i]
		done[i] = done[len(done)-1-i]
		done[len(done)-1-i] = b
	}
	return done
}

// Which blocks can run more than once in one call: those that lie on a cycle. Tarjan's algorithm.
@(private)
find_repeated :: proc(body: Body) -> [dynamic]bool {
	Visit :: struct { block: Block_Id, next: int }
	count := len(body.blocks)
	repeated, open := make([dynamic]bool, count), make([dynamic]bool, count)
	number, low := make([dynamic]int, count), make([dynamic]int, count)
	last := 1
	component: [dynamic]Block_Id
	work: [dynamic]Visit
	append(inout work, Visit{})
	append(inout component, 0)
	number[0], low[0], open[0] = 1, 1, true
	for len(work) > 0 {
		at := len(work) - 1
		v := work[at]
		b := v.block
		term := body.blocks[b].term
		if v.next < int(term.targets.count) {
			work[at].next += 1
			t := target_at(body, term, v.next)
			if t == b { repeated[b] = true }
			if number[t] == 0 {
				last += 1
				number[t], low[t], open[t] = last, last, true
				append(inout component, t)
				append(inout work, Visit{t, 0})
			} else if open[t] { low[b] = min(low[b], number[t]) }
			continue
		}
		pop(inout work)
		if at > 0 {
			parent := work[at-1].block
			low[parent] = min(low[parent], low[b])
		}
		if low[b] != number[b] { continue }
		alone := component[len(component)-1] == b
		for {
			x := pop(inout component)
			open[x] = false
			if !alone { repeated[x] = true }
			if x == b { break }
		}
	}
	return repeated
}
