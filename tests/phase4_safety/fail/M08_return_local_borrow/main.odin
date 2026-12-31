// expect: E0597
package m08

dangling :: proc() -> []int {
	buf := make([dynamic]int, 4)
	return buf[:]
}

main :: proc() {
	view := dangling()
}
