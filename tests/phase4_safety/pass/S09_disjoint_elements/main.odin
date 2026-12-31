// drops in run: 3
// prints: [2, 4, 3] | [2, 2, 3, 0] | [3, 2, 5, 0] | 7 5 | [2, 4]
package main

import "std:fmt"

bump :: proc(inout x: int, inout y: int) { x += 1; y += 2 }
bump_all :: proc(inout x: []int, inout y: []int) { x[0] += 1; y[0] += 2 }
bump_part :: proc(inout x: []int, inout y: int) { x[1] += 1; y += 2 }

halves :: proc(inout xs: [dynamic]int, middle: int) { bump_all(inout xs[:middle], inout xs[middle:]) }

run :: proc() {
	LAST :: 2
	a := [3]int{1, 2, 3}
	bump(inout a[0], inout a[1])
	fmt.print(a, "| ")
	b := make([dynamic]int, 4)
	bump(inout b[0], inout b[LAST])
	bump_part(inout b[0:2], inout b[LAST])
	b[LAST] -= 1
	bump_all(inout b[:1], inout b[1:2])
	b[1] -= 1
	fmt.print(b, "| ")
	halves(inout b, 2)
	fmt.print(b, "| ")
	rows: [2][dynamic]int
	append(inout rows[0], 7)
	view := rows[0][:]
	append(inout rows[1], 5)
	fmt.print(view[0], rows[1][0], "| ")
	c := [dynamic]int{1, 2}
	middle := len(c)/2
	for _ in 0..<1 { bump_all(inout c[:middle], inout c[middle:]) }
	fmt.println(c)
}

main :: proc() { run() }
