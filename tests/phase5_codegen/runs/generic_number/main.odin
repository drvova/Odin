package main

import "core:fmt"

lerp :: proc(a, b: $T, t: $E) -> T { return a*T(1-t) + b*T(t) }
sum  :: proc(first: $T, x: T, y: T) -> T { return first + x + y }

main :: proc() {
	fmt.println(lerp(f64(1), 2, 0.5), lerp(f32(1), 2.5, f32(0.25)), sum(u8(1), 2, 3), sum(1.5, 2, 3))
	n := 0
	for x in uint(0)..<1<<uint(2+1) { n += int(x) }
	for x in u8(1)..=2*3 { n += int(x) }
	fmt.println(n)
}
