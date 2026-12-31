package main

import "std:fmt"

shift :: proc(a, by: int) -> int { return a >> by }

main :: proc() {
	fmt.println(shift(8, 1))
	fmt.println(shift(8, -1))
}
