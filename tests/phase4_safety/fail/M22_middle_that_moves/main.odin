// expect: E0499
package main

import "std:fmt"

bump_all :: proc(inout x: []int, inout y: []int) { x[0] += 1; y[0] += 2 }

run :: proc() {
	a := make([dynamic]int, 4)
	for i in 0..<2 {
		middle := 3
		if i == 1 { middle = 1 }
		bump_all(inout a[:middle], inout a[middle:])
	}
	fmt.println(a)
}

main :: proc() { run() }
