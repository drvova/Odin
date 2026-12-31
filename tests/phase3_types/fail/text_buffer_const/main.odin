// expect: E0596
package main

import "std:fmt"
import "std:strings"

log :: proc(b: strings.Builder) { fmt.sbprint(inout b, 1) }

main :: proc() {}
