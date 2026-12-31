// expect: E0382
package main

import "std:fmt"

eat :: proc(sink xs: [dynamic]int) -> int { return len(xs) }

run :: proc() {
	xs := make([dynamic]int, 1)
	for i in 0..<3 {
		n := eat(sink xs)
		if n == 1 { xs = make([dynamic]int, 2) }
	}
}

main :: proc() { run() }
