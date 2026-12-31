// expect: E0502
package result_keeps_borrow

tail :: proc(inout xs: [dynamic]int) -> []int { return xs[1:] }

main :: proc() {
	buf := make([dynamic]int, 3)
	t := tail(inout buf)
	n := len(buf)
	m := t[0]
}
