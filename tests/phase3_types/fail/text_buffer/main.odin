// expect: E0308
package main

import "std:fmt"

Line :: struct { buf: [dynamic]u8, n: int }

main :: proc() {
	b: [dynamic]u8
	fmt.sbprint(b, 1)
	n := 0
	fmt.sbprint(inout n, 1)
	line := Line{}
	fmt.sbprint(inout line, 1)
	words: [dynamic]string
	fmt.sbprintf(inout words, "%d", 1)
}
