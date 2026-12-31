// expect: E0382
package main

import "std:fmt"

eat :: proc(sink xs: [dynamic]int) -> int { return len(xs) }

run :: proc() {
	xs := make([dynamic]int, 1)
	n := eat(sink xs)
	xs = make([dynamic]int, 2)
	n += eat(sink xs)
	fmt.println(n, len(xs))
}

main :: proc() { run() }
