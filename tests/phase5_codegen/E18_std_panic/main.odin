package main

import "std:fmt"

main :: proc() {
	out: [dynamic]u8
	fmt.append_uint(inout out, 7, 2)
	fmt.println(string(out[:]))
	fmt.append_uint(inout out, 7, 1)
}
