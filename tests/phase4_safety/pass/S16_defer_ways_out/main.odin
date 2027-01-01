// Ways out of a scope share what is deferred there, but not what each of them did before.
package main

import "std:fmt"

consume :: proc(sink x: [dynamic]int) {}

// `x` is gone on the first way out and still lent on the second one.
lent :: proc(first, second: bool) {
	other := [dynamic]int{7}
	x := [dynamic]int{5}
	v: []int
	defer { fmt.println(v) }
	if first {
		consume(sink x)
		v = other[:]
		return
	}
	v = x[:]
	if second { return }
	fmt.println("end")
}

// The same within a loop.
in_loop :: proc() {
	for i in 0..<3 {
		other := [dynamic]int{i}
		x := [dynamic]int{-i}
		v: []int
		defer { fmt.println(v) }
		if i == 0 {
			consume(sink x)
			v = other[:]
			continue
		}
		v = x[:]
		if i == 1 { continue }
	}
}

main :: proc() {
	lent(true, false)
	lent(false, true)
	lent(false, false)
	in_loop()
}
