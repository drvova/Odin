// expect: E0502
package main

import "std:fmt"

Views :: struct { ints: []int, floats: []f64 }

look :: proc(ints: []int, floats: []f64) -> Views { return Views{ints, floats} }

run :: proc() {
	ints, floats := make([dynamic]int, 1), make([dynamic]f64, 2)
	v := look(ints[:], floats[:])
	append(inout ints, 1)
	fmt.println(len(v.ints))
}

main :: proc() { run() }
