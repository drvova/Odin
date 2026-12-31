// expect: E0499
package main

import "std:fmt"

Pair :: struct { a, b: [dynamic]int }

both :: proc(inout p: Pair, inout y: [dynamic]int) { append(inout p.a, len(y)); append(inout y, len(p.a)) }

run :: proc() {
	p: Pair
	both(inout p, inout p.b)
	fmt.println(len(p.a))
}

main :: proc() { run() }
