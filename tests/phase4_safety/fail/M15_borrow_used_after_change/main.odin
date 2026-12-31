// expect: E0502
package main

import "std:fmt"

run :: proc() {
	xs := make([dynamic]int, 1)
	view := xs[:]
	if len(view) > 0 { append(inout xs, 1) }
	fmt.println(view[0])
}

main :: proc() { run() }
