package main

import "core:fmt"

outer :: proc(x: $T) -> T {
	inner :: proc(a: $T) -> T { return a * 2 }
	half  :: proc(a: $T) -> T { return a / 2 }
	both  :: proc(a: $T, b: T) -> T { return a + b }
	fmt.println(inner(200), half(5), both(i64(1), 300), inner(x))
	return x
}

main :: proc() {
	fmt.println(outer(u8(4)), outer(f64(4)), outer(i32(3)))
}
