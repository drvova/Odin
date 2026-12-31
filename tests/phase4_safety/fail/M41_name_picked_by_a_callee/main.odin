// expect: E0506
package main

import "std:fmt"

Name :: struct { text: String }

Names :: struct {
	all:   []Name,
	first: string,
}

pick :: proc(inout n: Names) { n.first = n.all[0].text }

main :: proc() {
	names := [dynamic]Name{{clone("first")}}
	n := Names{all = names[:]}
	pick(inout n)
	n.all = nil
	names[0].text = clone("second")
	fmt.println(n.first)
}
