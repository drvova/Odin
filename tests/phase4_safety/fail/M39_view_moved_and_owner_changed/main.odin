// expect: E0506
package main

import "std:fmt"

Views :: struct { a, b: []int }

move :: proc(inout v: Views) { v.b = v.a }

main :: proc() {
	list := [dynamic]int{1, 2, 3}
	v := Views{a = list[:]}
	move(inout v)
	v.a = nil
	list[0] = 9
	fmt.println(v.b)
}
