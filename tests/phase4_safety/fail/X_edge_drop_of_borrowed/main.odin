// expect: E0505
package edge_drop_of_borrowed

consume :: proc(sink buf: [dynamic]int) {}

run :: proc(cond: bool) -> int {
	other := make([dynamic]int, 1)
	buf := make([dynamic]int, 4)
	view := buf[:]
	if cond {
		view = other[:]
		consume(sink buf)
	}
	return view[0]
}

main :: proc() {}
