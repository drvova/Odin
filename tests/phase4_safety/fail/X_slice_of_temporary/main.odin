// expect: E0597
package slice_of_temporary

main :: proc() {
	view := make([dynamic]int, 3)[:]
	x := view[0]
}
