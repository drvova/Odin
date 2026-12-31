// expect: E0502
package main

import "std:fmt"

bump :: proc(inout x: []int) { x[0] += 1 }

run :: proc() {
	a := make([dynamic]int, 6)
	before: []int
	for i in 0..<2 {
		middle := 4 - i*3
		bump(inout a[middle:])
		fmt.println(len(before))
		before = a[:middle]
	}
}

main :: proc() { run() }
