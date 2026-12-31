// expect: E0133
package m09c

main :: proc() {
	x := 1.5
	y := transmute(u64)x
}
