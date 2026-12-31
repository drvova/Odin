// drops in run: 3
// prints: 2 | [0, 1, 2] | [2, 0, 9] | 3 3
package main

import "std:fmt"

Store :: struct { rows: [dynamic][dynamic]int }

find :: proc(xs: []int, k: int) -> []int {
	for x, i in xs { if x == k { return xs[i:] } }
	return nil
}

// The borrow is only returned on the path that leaves.
wide :: proc(inout s: Store) -> []int {
	for i in 0..<len(s.rows) {
		row := s.rows[i][:]
		if len(row) > 2 { return row }
	}
	append(inout s.rows, make([dynamic]int, 3))
	return s.rows[len(s.rows)-1][:]
}

run :: proc() {
	xs := make([dynamic]int, 1)
	view := xs[:]
	if len(view) > 0 { append(inout xs, 1) } else { fmt.println(view[0]) }
	fmt.print(len(xs), "| ")
	view = xs[:]
	n := len(view)
	append(inout xs, n)
	fmt.print(xs, "| ")
	ys := [dynamic]int{2, 0, 5}
	for y, i in ys { if y == 0 { pop(inout ys); append(inout ys, 9); break } }
	rest := find(ys[:], 0)
	m := len(rest)
	if m != 2 { append(inout ys, m) }
	fmt.print(ys, "| ")
	s: Store
	a := len(wide(inout s))
	fmt.println(a, len(wide(inout s)))
}

main :: proc() { run() }
