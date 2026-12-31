// drops in run: 2
// prints: 4 1 | 4 2 | 7
package main

import "std:fmt"

Pair :: struct { a, b: [dynamic]int, n: int }

both :: proc(inout x: [dynamic]int, inout y: [dynamic]int) { append(inout x, len(y)); append(inout y, len(x)) }

fill :: proc(inout p: Pair) {
	view := p.a[:]
	for x in p.a { append(inout p.b, x) }
	p.n = len(p.b)
	fmt.print(view[0], p.n, "| ")
}

run :: proc() {
	p: Pair
	append(inout p.a, 4)
	fill(inout p)
	both(inout p.a, inout p.b)
	fmt.print(p.a[0], len(p.a), "| ")
	list := make([dynamic]Pair, 2)
	append(inout list[1].a, 7)
	i := 1
	view := list[i].a[:]
	append(inout list[i].b, view[0])
	fmt.println(list[i].b[0])
}

main :: proc() { run() }
