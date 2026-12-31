package main

import "std:fmt"

pick :: proc(xs: []int, i: int) -> int {
	return xs[i]
}

main :: proc() {
	buf := make([dynamic]int, 3)
	fmt.println("last:", pick(buf[:], len(buf) - 1))
	fmt.println("past:", pick(buf[:], len(buf)))
}
