package main

import "core:fmt"
import "core:math"

NAN: f64 : 0h7ff8000000000000
MINUS: f64 : 0h8000000000000000
PLUS: f64 : 0.0

main :: proc() {
	fmt.println(min(1.0, NAN), max(1.0, NAN), min(NAN, 1.0), max(NAN, 1.0), clamp(NAN, 1.0, 2.0))
	fmt.println(min(PLUS, MINUS), min(MINUS, PLUS), max(PLUS, MINUS), max(MINUS, PLUS), min(0.0, -0.0), max(-0.0, 0.0))
	fmt.println(clamp(5, 10, 3), clamp(0.5, 1.0, 0.0), clamp(5, 1, 3), clamp(-5, 1, 3))
	nan, minus, plus := NAN, MINUS, PLUS
	fmt.println(min(1.0, nan), max(1.0, nan), min(nan, 1.0), max(nan, 1.0), clamp(nan, 1.0, 2.0))
	fmt.println(min(plus, minus), min(minus, plus), max(plus, minus), max(minus, plus))
	a, b, c: f32 = 0h7f800001, 0hff800001, 0h7c01
	d, e: f64 = 0h7f800001, 0h0200
	f, g: f32 = 0h00000001, 0h80000000
	fmt.printfln("%x %x %x %x %x %x %x", math.f32_bits(a), math.f32_bits(b), math.f32_bits(c), math.f64_bits(d), math.f64_bits(e), math.f32_bits(f), math.f32_bits(g))
}
