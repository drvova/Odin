// expect: E0499
package main

import "std:fmt"

bump :: proc(inout x: int, inout y: int) { x += 1; y += 2 }

run :: proc() {
	a := [3]int{1, 2, 3}
	bump(inout a[0], inout a[1])
	bump(inout a[1], inout a[1])
	fmt.println(a)
}

main :: proc() { run() }
