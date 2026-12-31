// expect: E0597
package borrow_of_argument

all :: proc(xs: [3]int) -> []int { return xs[:] }

main :: proc() {
	view := all([3]int{1, 2, 3})
	x := view[0]
}
