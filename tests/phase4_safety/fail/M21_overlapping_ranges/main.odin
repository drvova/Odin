// expect: E0499
package main

import "std:fmt"

bump_all :: proc(inout x: []int, inout y: []int) { x[0] += 1; y[0] += 2 }

run :: proc() {
	a := make([dynamic]int, 4)
	bump_all(inout a[0:3], inout a[2:4])
	fmt.println(a)
}

main :: proc() { run() }
