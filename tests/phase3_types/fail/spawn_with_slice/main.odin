// expect: E0277
package main

import "std:thread"

work :: proc(s: []int) {}
main :: proc() {
	a: [2]int
	t := thread.spawn(work, a[:])
}
