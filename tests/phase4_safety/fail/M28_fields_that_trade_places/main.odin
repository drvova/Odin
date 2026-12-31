// expect: E0502
package main

import "std:fmt"

Views :: struct { a, b: []int }

run :: proc() {
	xs := make([dynamic]int, 1)
	v := Views{a = xs[:]}
	v = Views{v.b, v.a}
	append(inout xs, 1)
	fmt.println(len(v.b))
}

main :: proc() { run() }
