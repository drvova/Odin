// expect: E0502
package main

import "std:fmt"

View :: struct { xs: []int, n: int }

run :: proc() {
	xs := make([dynamic]int, 1)
	v := View{xs[:], 1}
	if v.n == 2 { v.xs = nil }
	append(inout xs, 1)
	fmt.println(len(v.xs))
}

main :: proc() { run() }
