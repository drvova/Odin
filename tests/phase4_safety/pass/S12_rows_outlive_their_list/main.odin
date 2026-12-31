// drops in run: 4
// prints: 1 | 1 2 | a
package main

import "std:fmt"

first :: proc(rows: [][]int) -> []int { return rows[0] }

run :: proc() {
	xs := make([dynamic]int, 1)
	rows, kept: [dynamic][]int
	append(inout rows, xs[:])
	row := first(rows[:])
	for r in rows { append(inout kept, r) }
	append(inout kept, rows[0])
	clear(inout rows)
	fmt.print(len(row), "| ")
	fmt.print(len(kept[0]), len(kept), "| ")
	names := [dynamic]string{"a"}
	name := names[0]
	append(inout names, name)
	fmt.println(name)
}

main :: proc() { run() }
