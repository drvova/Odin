package main

import "std:fmt"
import "std:thread"

Node :: struct {
	name: string,
	kids: [dynamic]Node,
}

Expr :: union { int, Op }
Op :: struct { sign: rune, args: [dynamic]Expr }

eval :: proc(e: Expr) -> int {
	switch v in e {
	case int: return v
	case Op:
		total := 1 if v.sign == '*' else 0
		for a in v.args {
			if v.sign == '*' { total *= eval(a) } else { total += eval(a) }
		}
		return total
	}
	return 0
}

tree :: proc(depth: int) -> Node {
	n := Node{name = "n"}
	if depth > 0 { for _ in 0..<2 { append(inout n.kids, tree(depth-1)) } }
	return n
}

count :: proc(n: Node) -> int {
	c := 1
	for k in n.kids { c += count(k) }
	return c
}

Map :: struct($K: typeid, $V: typeid) { keys: [dynamic]K, vals: [dynamic]V }

put :: proc(inout m: Map($K, $V), k: K, sink v: V) {
	for x, i in m.keys { if x == k { m.vals[i] = v; return } }
	append(inout m.keys, k)
	append(inout m.vals, v)
}

get :: proc(m: Map($K, $V), k: K) -> (V, bool) {
	for x, i in m.keys { if x == k { return m.vals[i], true } }
	return {}, false
}

sort :: proc(inout xs: []int) {
	for i in 1..<len(xs) {
		for j := i; j > 0 && xs[j-1] > xs[j]; j -= 1 {
			t := xs[j]
			xs[j] = xs[j-1]
			xs[j-1] = t
		}
	}
}

longest :: proc(a, b: []int) -> []int { return a if len(a) >= len(b) else b }

work :: proc(sink xs: [dynamic]int, id: int) {
	xs := xs
	sort(inout xs[:])
	assert(xs[0] <= xs[len(xs)-1])
}

State :: enum { Start, Mid, End }

defers :: proc(n: int) -> int {
	out := make([dynamic]int)
	defer { fmt.print("d1 "); fmt.println(len(out)) }
	for i in 0..<n {
		defer append(inout out, i)
		if i == 1 { continue }
		if i == 3 { return len(out) }
	}
	return -1
}

fold :: proc(xs: []$T, init: $A, f: proc(a: A, x: T) -> A) -> A {
	acc := init
	for x in xs { acc = f(acc, x) }
	return acc
}

main :: proc() {
	e: Expr = Op{sign = '+', args = [dynamic]Expr{1, Op{sign = '*', args = [dynamic]Expr{2, 3}}, 4}}
	fmt.println(eval(e))
	t := tree(6)
	fmt.println(count(t))
	m: Map(string, int)
	put(inout m, "a", 1)
	put(inout m, "b", 2)
	put(inout m, "a", 3)
	v, ok := get(m, "a")
	w, no := get(m, "zz")
	fmt.println(v, ok, w, no, m)
	xs := [dynamic]int{5, 2, 9, -1, 7}
	ys := [3]int{1, 2, 3}
	{
		l := longest(xs[:], ys[:])
		fmt.println(l[1:3], len(l))
	}
	sort(inout xs[:])
	fmt.println(xs)
	threads := make([dynamic]thread.Thread)
	for i in 0..<16 {
		data := clone(xs)
		for j in 0..<200 { append(inout data, (j * 7919) % 101) }
		append(inout threads, thread.spawn(work, sink data, i))
	}
	for len(threads) > 0 { thread.join(pop(inout threads)) }
	fmt.println(defers(5))
	fmt.println(fold(xs[:], 0.5, proc(a: f64, x: int) -> f64 { return a + f64(x) }))
	state := State.Start
	steps := 0
	loop: for {
		switch state {
		case .Start: state = .Mid
		case .Mid:   state = .End
		case .End:   break loop
		}
		steps += 1
	}
	grid := [2][2][dynamic]int{}
	append(inout grid[1][0], 4, 5)
	grid[0][1] = clone(grid[1][0])
	grid[1][0][1] += 10
	fmt.println(steps, state, grid)
	s := "h\u00e9llo?? \"q\" __x"
	fmt.println(len(s), s, s[1:3], 'é', s == "x", "abc" < "abd")
	fmt.printf("%d%% of %s\n", 50, "all")
	f: proc(x: int) -> int
	fmt.println(f == nil)
	a, b := 1, 2
	a, b = b, a
	fmt.println(a, b, 0.1 + 0.2, 1.0e21, 1.0e20, 123456.789, f32(16777216.0), 1e-7)
}
