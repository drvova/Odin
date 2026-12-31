// expect: E0597
package main

import "std:fmt"

Pair :: struct { a, b: string }

swap :: proc(inout p: Pair) { p.a, p.b = p.b, p.a }

get :: proc() -> string {
	text := clone("some text on the heap")
	p := Pair{a = text}
	swap(inout p)
	return p.b
}

main :: proc() { fmt.println(get()) }
