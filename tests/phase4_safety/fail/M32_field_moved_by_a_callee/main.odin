// expect: E0597
package main

import "std:fmt"

Pair :: struct { a, b: string }

// The caller does not see which field goes where.
move :: proc(inout p: Pair) { p.b = p.a }

main :: proc() {
	p: Pair
	{
		text := clone("some text on the heap")
		p.a = text
		move(inout p)
		p.a = ""
	}
	fmt.println(p.b)
}
