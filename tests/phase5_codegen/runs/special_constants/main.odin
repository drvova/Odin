package main

import "core:fmt"
import "core:math"

NAN      :: 0h7ff8000000000000
QUIET    :: 0h7ff8000000000123
MINUS    :: 0hfff8000000000001
INFINITE :: 0h7ff0000000000000
SINGLE: f32 : 0h7fc00007
HALF: f64 : 0h3555
TINY: f64 : 0h0001

main :: proc() {
	x, y, z: f64 = NAN, QUIET, MINUS
	single := SINGLE
	fmt.printfln("%x %x %x %x", math.f64_bits(x), math.f64_bits(y), math.f64_bits(z), math.f32_bits(single))
	fmt.println(x != x, x == x, f64(INFINITE) > 1.0e308, f64(-INFINITE) < -1.0e308, f64(-INFINITE) == f64(-INFINITE))
	fmt.printfln("%x %x", math.f64_bits(HALF), math.f64_bits(TINY))
	plus, minus := 0.0, 0.0
	minus = -plus
	fmt.printfln("%x %x", math.f64_bits(abs(minus)), math.f64_bits(-0.0))
	fmt.println(min(x, 1.0), max(x, 1.0), min(2.0, x), max(2.0, x), clamp(x, 1.0, 2.0))
}
