// expect: E0133
package main

main :: proc() {
	x := 1
	unsafe {
		p := &x
	}
	q := &x
}
