// expect: E0499
package m05

swap :: proc(inout a: int, inout b: int) {
	t := a
	a = b
	b = t
}

main :: proc() {
	a := 1
	swap(inout a, inout a)
}
