// expect: E0597
package main

import "std:fmt"

Names :: struct { first, last: string }

run :: proc() {
	n: Names
	{
		inner := clone("q")
		n = Names{inner, "x"}
		n.last = inner
		n.first = "x"
	}
	fmt.println(n.last)
}

main :: proc() { run() }
