// expect: E0382 21:3
// What is wrong on one way out is reported there, and not at another one that returns the same result.
package main

import "std:fmt"

eat :: proc(sink xs: [dynamic]int) { fmt.println("eaten", len(xs)) }

f :: proc(way: int) -> (r: [dynamic]int) {
	r = [dynamic]int{1}
	if way == 0 {
		defer { fmt.println("a") }
		return
	}
	if way == 1 {
		defer {
			fmt.println("b")
			fmt.println("c")
		}
		eat(sink r)
		return
	}
	return
}

main :: proc() { fmt.println(len(f(0))) }
