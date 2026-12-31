// expect: E0597
package main

import "std:fmt"

Name :: struct {
	text: String,
	view: string,
}

// Unlike a slice in a struct, one that is lent as `inout` can be written to.
point :: proc(inout names: []Name) { names[0].view = names[1].text }

main :: proc() {
	names := [2]Name{{clone("a"), ""}, {clone("b"), ""}}
	point(inout names[:])
	names[1].text = clone("c")
	fmt.println(names[0].view)
}
