package main

import "std:fmt"

Stack :: struct($T: typeid) {
	items: [dynamic]T,
}

push :: proc(inout s: Stack($T), sink x: T) {
	append(inout s.items, sink x)
}

top :: proc(s: Stack($T)) -> (T, bool) {
	if len(s.items) == 0 {
		zero: T
		return zero, false
	}
	return s.items[len(s.items)-1], true
}

largest :: proc(xs: []$T) -> T {
	best := xs[0]
	for x in xs { if x > best { best = x } }
	return best
}

zero_of :: proc($T: typeid, n: int) -> [dynamic]T {
	return make([dynamic]T, n)
}

apply :: proc(x: $T, f: proc(x: T) -> $U) -> U {
	return f(x)
}

is_even :: proc(x: int) -> bool { return x % 2 == 0 }

main :: proc() {
	s: Stack(int)
	push(inout s, 3)
	push(inout s, 4)
	x, ok := top(s)
	words: Stack(string)
	push(inout words, "a")
	fs := [3]f64{1, 3, 2}
	zs := zero_of(u8, 3)
	fmt.println(x, ok, largest(fs[:]), len(zs), apply(10, is_even), apply(2.5, proc(x: f64) -> string { return "lit" }))
}
