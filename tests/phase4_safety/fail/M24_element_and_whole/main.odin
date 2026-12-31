// expect: E0502
package main

import "std:fmt"

run :: proc() {
	rows := make([dynamic][dynamic]int, 2)
	append(inout rows[0], 7)
	view := rows[0][:]
	append(inout rows[1], 5)
	append(inout rows, nil)
	fmt.println(view[0])
}

main :: proc() { run() }
