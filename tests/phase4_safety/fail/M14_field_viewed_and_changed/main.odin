// expect: E0502
package main

import "std:fmt"

Pair :: struct { a, b: [dynamic]int }

run :: proc() {
	p: Pair
	append(inout p.a, 4)
	view := p.a[:]
	append(inout p.b, view[0])
	append(inout p.a, view[0])
	fmt.println(view[0])
}

main :: proc() { run() }
