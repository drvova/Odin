package main

import "std:fmt"
import "std:thread"

Row :: struct {
	name:  string,
	cells: [dynamic]int,
	notes: [dynamic][dynamic]int,
}

Blob :: union { [dynamic]int, string }

consume :: proc(sink buf: [dynamic]int) -> int { return len(buf) }

conditional :: proc(cond: bool) -> int {
	buf := make([dynamic]int, 10)
	if cond { return consume(sink buf) }
	return -1
}

partly :: proc(cond: bool) -> int {
	buf, spare := make([dynamic]int, 3), make([dynamic]int, 4)
	n := 0
	if cond { n = consume(sink buf) } else { n = consume(sink spare) }
	return n
}

early :: proc(stop: int) -> int {
	total := 0
	for i in 0..<10 {
		tmp := make([dynamic]int, i)
		if i == 2 { continue }
		if i == stop { return total }
		total += consume(sink tmp)
	}
	return total
}

build :: proc(name: string, n: int) -> Row {
	row := Row{name = name}
	for i in 0..<n {
		append(inout row.cells, i * i)
		append(inout row.notes, make([dynamic]int, i))
	}
	return row
}

take_cells :: proc(sink row: Row) -> [dynamic]int { return row.cells } // drops the notes

replace :: proc(inout buf: [dynamic]int) -> [dynamic]int {
	old := buf
	buf = make([dynamic]int, 1)
	return old
}

sum :: proc(xs: []int) -> int {
	total := 0
	for x in xs { total += x }
	return total
}

worker :: proc(sink data: [dynamic]int, factor: int) {
	fmt.println("worker", sum(data[:]) * factor)
}

main :: proc() {
	fmt.println(conditional(true), conditional(false))
	fmt.println(partly(true), partly(false))
	fmt.println(early(5), early(99))
	rows := make([dynamic]Row)
	append(inout rows, build("one", 3), build("two", 5))
	rows[0] = build("three", 2) // the old row is dropped here
	last := pop(inout rows)
	cells := take_cells(sink last)
	old := replace(inout cells)
	fmt.println(old[:], cells, len(rows))
	blobs := make([dynamic]Blob)
	append(inout blobs, make([dynamic]int, 2), "text")
	blobs[0] = "short"
	append(inout blobs, make([dynamic]int, 1))
	fmt.println(blobs)
	t := thread.spawn(worker, sink old, 2)
	thread.join(sink t)
	defer fmt.println("deferred")
	{
		other := thread.spawn(worker, clone(rows[0].cells), 3) // joined when dropped, at the end of the block
		clear(inout rows)
	}
	fmt.println("joined")
}
