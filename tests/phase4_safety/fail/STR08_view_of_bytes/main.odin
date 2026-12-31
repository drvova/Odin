// expect: E0506 7:2
package main

main :: proc() {
	bytes := [dynamic]u8{'a', 'b'}
	text := string(bytes[:])
	bytes[0] = 'x'
	assert(text == "ab")
}
