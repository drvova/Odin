package main

import "core:fmt"
import "core:math"

INFINITE :: 0h7ff0000000000000 * -1
NAN      :: 0h7ff8000000000000 + 1

main :: proc() {
	x: u64 = 1<<64 - 1
	y: u64 = (1<<100 + 1<<40) >> 50
	z: f64 = 1 << 200
	fmt.println(x, y, z, (1<<70)>>60)
	fmt.println(1.0e309/10.0, 1e400/1e399, 1e400 > 1e399)
	w: f64 = 170141183460469231731687303715884105728
	fmt.println(w, 340282366920938463463374607431768211456/(1<<100))
	fmt.println(INFINITE, math.f64_bits(NAN)&0xfff0000000000000)
	fmt.println(clamp(0h7ff8000000000000+1.0, 0.1, 0.5), min(0.5, 0h7ff8000000000000+1.0))
	v: f64 = (0.0 + 1.0e308*10.0) / 10.0
	fmt.println(v)
}
