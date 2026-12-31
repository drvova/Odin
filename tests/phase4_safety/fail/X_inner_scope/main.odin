// expect: E0597
package inner_scope

main :: proc() {
	view: []int
	{
		buf := make([dynamic]int, 4)
		view = buf[:]
	}
	x := view[0]
}
