// expect: E0597
package main

import "std:fmt"

Names :: struct { count: map[string]int, name: string }

note :: proc(inout n: Names) { n.count[n.name] = 1 }

main :: proc() {
	n: Names
	{
		text := clone("some text on the heap")
		n.name = text
		note(inout n)
		n.name = ""
	}
	fmt.println(n.count)
}
