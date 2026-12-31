// expect: E0502
package m06

push_all :: proc(inout dst: [dynamic]int, in src: [dynamic]int) {
	for x in src { append(inout dst, x) }
}

main :: proc() {
	buf := make([dynamic]int, 4)
	push_all(inout buf, in buf)
}
