package main

import "core:fmt"
import "core:math"

BEYOND :: 1.0e308 * 10
BACK   :: BEYOND / 100

main :: proc() {
	a, b: f64 = 1.0e308*10/10, 1.0e200*1.0e200-1.0e200*1.0e200
	fmt.printfln("%x %x %x", math.f64_bits(a), math.f64_bits(b), math.f64_bits(BACK))
	fmt.println(BEYOND > 1.0e308, BEYOND/BEYOND)
	// The digits that an f64 has no room for.
	fmt.println(int(9007199254740993.0), int(1.0e17+1), i64(9223372036854774785.0), int(1.0e18/8.0+1.0), int(-9007199254740993.0))
	fmt.println((1+0e0)/2, 7%(3+0e0), 0e5)
	c: f64 = 1e30 % 7
	d: f64 = -1e30 %% 7
	e: f64 = 1e30 % -7
	fmt.println(c, d, e, int(-79%(1e25-17)))
}
