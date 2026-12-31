// expect: E0308 4:5
package main
main :: proc() {
	m: map[int][1<<26]u8
	assert(len(m) == 0)
}
