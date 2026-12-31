// expect: E0597
package main

import "std:fmt"

run :: proc() {
	view: []int
	for i in 0..<2 {
		xs := make([dynamic]int, 1)
		if i == 0 { continue }
		view = xs[:]
		if len(view) > 0 { break }
	}
	fmt.println(len(view))
}

main :: proc() { run() }
