// expect: E0133
package main

import "std:c"

text :: proc() -> string {
	s: string
	unsafe { p: cstring = "abc"; s = string(p) }
	return s
}

pin :: proc() { p := new_clone(5) }

main :: proc() {}
