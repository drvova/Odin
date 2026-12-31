// expect: E0502
package main

import "std:fmt"

main :: proc() {
	b := [dynamic]u8{'a'}
	fmt.sbprint(inout b, b[:])
}
