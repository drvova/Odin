package main

import "core:fmt"

first :: proc(a: $T, s: $S/[]T) -> T { return s[0] + a }
count :: proc($T: typeid, s: $S/[]T) -> int { return len(s) }

outer :: proc(e: $T) -> int {
	inner :: proc($T: typeid, x: $S/[]T) -> int { return len(x) }
	z, y := [2]T{e, e}, [3]u8{1, 2, 3}
	return inner(T, z[:])*10 + inner(u8, y[:])
}

A :: (B)
V :: struct { a: A, n: int }
B :: [dynamic]V

main :: proc() {
	x := [2]int{4, 5}
	fmt.println(first(1, x[:]), count(int, x[:]), outer(4), outer("a"))
	v: V
	append(inout v.a, V{n = 4})
	fmt.println(v.a[0].n)
}
