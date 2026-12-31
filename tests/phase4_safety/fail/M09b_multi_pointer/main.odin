// expect: E0133
package m09b

main :: proc() {
	unsafe {
		buf := make([dynamic]int, 4)
		p := raw_data(buf)
		x := p[0]
	}
	q: [^]int
	y := q[1]
}
