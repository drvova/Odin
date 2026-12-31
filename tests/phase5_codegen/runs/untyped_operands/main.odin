package main

import "std:fmt"

A :: min(1, 2)
B :: max(1.5, 0.5)

main :: proc() {
	n := 3
	mask: u32 = 8
	if (1 << uint(n)) & mask != 0 { fmt.println("set") }
	x: u8 = min(200, 100)
	y: u8 = A
	z: f32 = B
	fmt.println(x, y, z, abs(-3))
}
