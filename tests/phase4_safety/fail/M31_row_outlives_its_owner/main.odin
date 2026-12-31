// expect: E0502
package main

import "std:fmt"

first :: proc(rows: [][]int) -> []int { return rows[0] }

run :: proc() {
	xs := make([dynamic]int, 1)
	rows: [dynamic][]int
	append(inout rows, xs[:])
	row := first(rows[:])
	clear(inout rows)
	append(inout xs, 1)
	fmt.println(len(row))
}

main :: proc() { run() }
