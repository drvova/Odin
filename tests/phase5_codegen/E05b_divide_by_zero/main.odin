package main

import "std:fmt"

divide :: proc(a, b: int) -> int { return a / b }

main :: proc() {
	fmt.println(divide(7, 2))
	fmt.println(divide(1, 0))
}
