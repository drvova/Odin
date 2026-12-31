// drops in run: 7
// prints: x z | w e | 3 | w | qx
package main

import "std:fmt"

Names :: struct { first, last: string, count: int }
Views :: struct { ints: []int, floats: []f64 }

look :: proc(ints: []int, floats: []f64) -> Views { return Views{ints, floats} }

run :: proc() {
	a, b := clone("q"), clone("w")
	n := Names{first = a}
	n.first = "x"
	a = clone("z") // nothing in `n` refers to the old text any more
	fmt.print(n.first, a, "| ")
	n = Names{a, b, 1}
	last := n.last
	a = clone("e")
	fmt.print(last, a, "| ")
	n.count = 3
	fmt.print(n.count, "| ")
	n = Names{first = b}
	n = Names{n.last, n.first, 2}
	n.last = clone_of(b)
	fmt.print(n.last, "| ")
	ints, floats := make([dynamic]int, 1), make([dynamic]f64, 2)
	v := look(ints[:], floats[:])
	append(inout ints, len(v.floats))
	{
		inner := clone("q")
		n.first = inner
		fmt.print(n.first)
		n.first = "x"
	}
	fmt.println(n.first)
}

clone_of :: proc(s: string) -> string { return s }

main :: proc() { run() }
