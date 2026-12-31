// expect: E0506
package assign_while_borrowed

main :: proc() {
	buf := make([dynamic]int, 4)
	view := buf[:]
	buf = make([dynamic]int, 1)
	x := view[0]
}
