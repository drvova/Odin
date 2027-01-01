package main

import "core:fmt"

THOUSAND :: 1e3
HUGE     :: 1e10 * 1e10

main :: proc() {
	x := 1e3
	fmt.println(x/7, THOUSAND/7, 1e3/7.0, 1e3%7, 1.0e3/7, 25e-1*2)
	y: f64 = 1e3 / 7
	z: f64 = 100000000000 * 10000000000
	fmt.println(y, z, f64(HUGE), HUGE/1e18, 7e39/4e38, -HUGE/1e19, 1e40-1e40+3)
	fmt.println(HUGE > 1e19, 1e40 == 1e39*10, min(HUGE, 5), abs(-1e30)/1e29, f32(1e10*1e10))
	list: [1e1]int
	fmt.println(len(list), 1<<uint(1e1))
}
