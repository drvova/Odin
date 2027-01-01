// What is declared in a generic procedure is another type for every `T`, also in a default argument, and also in a generic type there.
package main

import "std:fmt"

in_default :: proc(h: proc() -> int = proc() -> int {
	g :: proc(x: $T) -> int {
		X :: struct { a: T, b: int }
		same := proc(y: T) -> T { return y }
		y := X{same(x), 7}
		fmt.println(y.a, y)
		return y.b
	}
	return g(1)*1000 + g(true)
}) -> int { return h() }

in_generic :: proc(x: $T) -> int {
	Y :: struct { v: T }
	S :: struct($U: typeid) { a: struct { y: Y, u: U } }
	s: S(bool)
	s.a.y.v = x
	fmt.println(s.a.y.v, s)
	return 1
}

main :: proc() { fmt.println(in_default(), in_generic(1), in_generic("abc")) }
