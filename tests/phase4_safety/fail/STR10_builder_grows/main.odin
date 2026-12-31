// expect: E0502 9:23
package main

import "std:strings"

main :: proc() {
	b := strings.builder_make()
	text := strings.to_string(b)
	strings.write_string(inout b, "more")
	assert(text == "")
}
