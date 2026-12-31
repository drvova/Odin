package main

import "std:fmt"

try :: proc(c: bool) -> (n: int, ok: bool) {
	defer if !ok { fmt.println("failed") }
	if c { return 3, true }
	return
}
forward :: proc() -> (n: int, ok: bool) {
	defer { fmt.println("saw", n, ok); n += 1 }
	return try(true)
}
build :: proc(size: int) -> (list: [dynamic]int, err: bool) {
	defer append(inout list, size)
	list = make([dynamic]int, 1)
	if size > 2 { return make([dynamic]int, size), false }
	return
}
swap :: proc(a, b: int) -> (x, y: int) {
	x, y = a, b
	return y, x
}

main :: proc() {
	a, b := try(true)
	fmt.println(a, b)
	c, d := try(false)
	fmt.println(c, d)
	e, f := forward()
	fmt.println(e, f)
	for size in 2..=3 {
		list, err := build(size)
		fmt.println(list, err)
	}
	x, y := swap(1, 2)
	fmt.println(x, y)
}
