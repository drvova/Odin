package nll

consume :: proc(sink buf: [dynamic]int) {}
first :: proc(view: []int) -> int { return view[0] }

Pair :: struct {
	a, b: [dynamic]int,
	n:    int,
}

both :: proc(inout a: [dynamic]int, inout b: [dynamic]int) { append(inout a, len(b)) }

fill :: proc(inout s: []int) { for inout x, i in s { x = i } }

choose :: proc(sink a: [dynamic]int, sink b: [dynamic]int, left: bool) -> [dynamic]int {
	if left { return a }
	return b
}

swap_out :: proc(inout buf: [dynamic]int) -> [dynamic]int {
	old := buf
	buf = make([dynamic]int, 1)
	return old
}

main :: proc() {
	buf := make([dynamic]int, 4)
	view := buf[:]
	n := first(view)
	append(inout buf, n) // the borrow ended with its last use
	append(inout buf, len(buf))
	fill(inout buf[:])

	p := Pair{a = make([dynamic]int, 1), b = make([dynamic]int, 1)}
	both(inout p.a, inout p.b) // disjoint fields
	consume(sink p.a)
	p.a = make([dynamic]int, 2) // whole again
	n = len(p.a) + p.n

	for i in 0..<3 {
		tmp := make([dynamic]int, i+1)
		if i == 1 { continue }
		consume(sink tmp)
	}
	for {
		consume(sink buf)
		break
	}
	buf = make([dynamic]int, 2)
	old := swap_out(inout buf)
	c := choose(sink old, sink buf, true)
	c[0] += first(c[:])
	rows := make([dynamic][dynamic]int, 2)
	append(inout rows[0], 5)
	row := pop(inout rows)
	append(inout rows, sink row)
	lists: [dynamic][]int
	append(inout lists, c[:])
	n = len(lists[0])
	defer append(inout c, 1)
}
