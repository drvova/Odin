// expect: E0512
package transmute_size

main :: proc() {
	x: u32 = 1
	unsafe { y := transmute(f64)x }
}
