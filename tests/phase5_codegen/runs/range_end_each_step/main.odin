package main

import "core:fmt"

Row :: struct { cells: [dynamic]int }

end :: proc(inout calls: int) -> int { calls += 1; return 3 }

main :: proc() {
	n := 5
	for i in 0..<n { fmt.print(i, ""); if i == 1 { n = 3 } }
	fmt.println()
	n = 2
	for i in 0..=n { fmt.print(i, ""); if n < 5 { n += 1 } }
	fmt.println()
	n = 5
	for i in 0..=n { fmt.print(i, ""); if i == 1 { n = 0 } }
	fmt.println()
	row: Row
	append(inout row.cells, 1)
	for i in 0..<len(row.cells) { if row.cells[i] < 5 { append(inout row.cells, row.cells[i]+1) } }
	fmt.println(row.cells)
	calls, turns := 0, 0
	for _ in 0..<end(inout calls) { turns += 1; if turns == 2 { continue } }
	fmt.println(calls, turns)
	from := 0
	for i in from..<3 { from = 10; fmt.print(i, "") }
	fmt.println()
	for x in u8(253)..=255 { fmt.print(x, "") }
	fmt.println()
}
