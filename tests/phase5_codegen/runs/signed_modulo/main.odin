package main

import "std:fmt"

// From variables, so that the program computes it and not the compiler.
show :: proc(a, b: int) { fmt.println(a / b, a % b, a %% b) }

main :: proc() {
	for a in ([]int{-7, 7, -6, 6, 0}) { for b in ([]int{3, -3}) { show(a, b) } }
	x, y := i8(-128), i8(3)
	fmt.println(x % y, x %% y, x %% -y)
}
