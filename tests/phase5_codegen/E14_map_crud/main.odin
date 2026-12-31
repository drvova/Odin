package main

import "std:fmt"

Color :: enum u8 { Red, Green, Blue }
Point :: struct { x, y: int }

// Any key type, through a generic procedure.
count :: proc(inout seen: map[$K]int, key: K) -> int {
	seen[key] += 1
	return seen[key]
}

main :: proc() {
	// Creation, in every way there is.
	m: map[string]int
	sized := make(map[int]int, 100)
	empty := make(map[int]int)
	literal := map[string]int{"one" = 1, "two" = 2, "one" = 11}
	fmt.println(m, len(m), m == nil, sized, len(sized), empty, literal, literal != nil)

	// Insertion, replacement, lookup.
	m["a"] = 1
	m["b"] = 2
	m["a"] = 3
	m["c"] += 4
	m["c"] *= 10
	fmt.println(m, len(m), m["a"], m["nothing"])
	v, ok := m["b"]
	w, missing := m["x"]
	fmt.println(v, ok, w, missing)
	if n, found := m["c"]; found { fmt.println("c is", n) }
	fmt.println(m["a"] or_else 7, m["x"] or_else 7)
	fmt.println("a" in m, "x" in m, "a" not_in m, "x" not_in m, "" in m)

	// Deletion keeps the order of the others.
	key, old := delete_key(inout m, "a")
	fmt.println(key, old, m, "a" in m)
	none, zero := delete_key(inout m, "a")
	fmt.println(none == "", zero, len(m))
	m["a"] = 5
	fmt.println(m)
	clear(inout m)
	fmt.println(m, len(m), "b" in m)
	m["again"] = 1
	fmt.println(m)

	// Iteration, with the values lent.
	for k, inout value in literal { value += len(k) }
	total := 0
	for k in literal { total += len(k) }
	for k, value in literal { fmt.println(k, value); total += value }
	fmt.println(total)
	for k in literal { if k == "two" { continue }; fmt.println(k); break }

	// Many entries: growth, removal and reuse.
	for i in 0..<5000 { sized[i*i - 3*i] = i }
	fmt.println(len(sized))
	for i in 0..<5000 { if i%7 != 0 { delete_key(inout sized, i*i - 3*i) } }
	sum, seen := 0, 0
	for k, i in sized {
		assert(k == i*i - 3*i, "the wrong value")
		sum += i
		seen += 1
	}
	fmt.println(len(sized), seen, sum)
	for round in 0..<200 {
		for i in 0..<10 { empty[round*10+i] = i }
		for i in 0..<10 { delete_key(inout empty, round*10+i) }
	}
	fmt.println(len(empty), empty)

	// Keys of other types.
	colors := map[Color]string{.Red = "r", .Blue = "b"}
	colors[.Green] = "g"
	fmt.println(colors, colors[.Blue], .Green in colors)
	grid := map[Point]rune{Point{1, 2} = 'x'}
	grid[Point{0, -1}] = 'y'
	fmt.println(grid, grid[Point{1, 2}], Point{2, 1} in grid)
	pairs: map[[2]u8]bool
	pairs[[2]u8{1, 2}] = true
	fmt.println(pairs, pairs[[2]u8{1, 2}], pairs[[2]u8{2, 1}])
	flags := map[bool]int{true = 1}
	flags[1 > 2] = 0
	fmt.println(flags)
	extremes := map[i64]u64{min(i64) = 0, max(i64) = max(u64), -1 = 1}
	fmt.println(extremes)
	runes: map[rune]int
	ints: map[u8]int
	for i in 0..<300 { count(inout ints, u8(i % 256)) }
	fmt.println(count(inout runes, 'é'), count(inout runes, 'é'), len(ints), ints[43], ints[44])

	// Both sides of an assignment may look at the same map.
	fib := map[int]int{0 = 0, 1 = 1}
	for i in 2..=50 { fib[i] = fib[i-1] + fib[i-2] }
	fmt.println(fib[50], len(fib))
	fib[len(fib)] = len(fib)
	fmt.println(fib[51])
}
