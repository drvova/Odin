// expect: E0597
package main

import "std:fmt"

Pair  :: struct { a, b: string }
Outer :: struct { id: int, pair: Pair }

inner :: proc(inout p: Pair) { p.b = p.a }
move  :: proc(inout p: Pair) { inner(inout p) }

main :: proc() {
	o: Outer
	{
		text := clone("some text on the heap")
		o.pair.a = text
		move(inout o.pair)
		o.pair.a = ""
	}
	fmt.println(o.pair.b)
}
