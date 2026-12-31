// expect: E0133
package main

show :: proc(x: int) {}
main :: proc() {
	x := [2]int{1, 2}
	unsafe {
		p := raw_data(x[:])
		show(p[0])
	}
	q := raw_data(x[:])
}
