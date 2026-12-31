// expect: E0133
package main

main :: proc() {
	x := 1.5
	y := transmute(u64)x
}
