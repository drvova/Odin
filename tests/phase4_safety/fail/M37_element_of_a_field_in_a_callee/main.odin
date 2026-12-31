// expect: E0597
package main

import "std:fmt"

List :: struct { all: []string, first: string }

take :: proc(inout l: List) { l.first = l.all[0] }

main :: proc() {
	l: List
	{
		text := clone("some text on the heap")
		words := []string{text}
		l.all = words
		take(inout l)
		l.all = nil
	}
	fmt.println(l.first)
}
