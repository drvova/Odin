package main

import "std:fmt"

SCALE: f32 : 0.1
B: int : 1152921573326323713

// A constant expression has the value it would have at run time.
main :: proc() {
	s := SCALE
	fmt.println(f64(SCALE) == f64(s), i64(f64(SCALE) * 1e9), i64(f64(s) * 1e9))
	a: f32 = 16777217
	b: f32 = 16777216
	o: f32 = 1
	fmt.println(f32(16777217) == f32(16777216), a == b)
	fmt.println(int(f32(16777217)), int(a))
	fmt.println(f32(16777216) + f32(1) - f32(16777216), b + o - b)
	n := B
	fmt.println(int(f32(B)), int(f32(n)))
	when f32(16777217) == f32(16777216) { fmt.println("equal") } else { fmt.println("different") }
}
