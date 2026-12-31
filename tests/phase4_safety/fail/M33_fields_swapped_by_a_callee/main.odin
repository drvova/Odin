// expect: E0597
package main

import "std:fmt"

Pair :: struct { a, b: string }

swap :: proc(inout p: Pair) { p.a, p.b = p.b, p.a }

main :: proc() {
	p: Pair
	{
		text := clone("some text on the heap")
		p.a = text
		swap(inout p)
		p.a = ""
	}
	fmt.println(p.b)
}
