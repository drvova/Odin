// expect: E0505
package m07

consume :: proc(sink buf: [dynamic]int) {}
first :: proc(in view: []int) -> int { return view[0] }

main :: proc() {
	buf := make([dynamic]int, 4)
	view := buf[:]
	consume(sink buf)
	x := first(view)
}
