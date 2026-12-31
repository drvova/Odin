// expect: E0308 6:21
package main

main :: proc() {
	s := clone("abc")
	b := ([dynamic]u8)(s)
}
