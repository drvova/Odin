// Types made of two of the next, whose names and types in C would double each time.
package main

import "std:fmt"
import "std:thread"

P  :: struct($A, $B: typeid) { a: [dynamic]A, b: [dynamic]B }
A1 :: P(int, bool)
A2 :: P(A1, A1)
A3 :: P(A2, A2)
A4 :: P(A3, A3)
A5 :: P(A4, A4)
A6 :: P(A5, A5)
// Differs from `A6` in the innermost place only.
B1 :: P(int, int)
B2 :: P(A1, B1)
B3 :: P(A2, B2)
B4 :: P(A3, B3)
B5 :: P(A4, B4)
B6 :: P(A5, B5)

F1 :: proc(a: int, b: int) -> int
F2 :: proc(a: F1, b: F1) -> F1
F3 :: proc(a: F2, b: F2) -> F2
F4 :: proc(a: F3, b: F3) -> F3
F5 :: proc(a: F4, b: F4) -> F4

add :: proc(a: int, b: int) -> int { return a + b }
mul :: proc(a: int, b: int) -> int { return a * b }
f2  :: proc(a: F1, b: F1) -> F1 { return add if a(2, 3) > b(2, 3) else mul }
f3  :: proc(a: F2, b: F2) -> F2 { return b }
f4  :: proc(a: F3, b: F3) -> F3 { return a }
f5  :: proc(a: F4, b: F4) -> F4 { return b }

count :: proc(x: $T) -> int { return len(x.a) + 10*len(x.b) }
pick  :: proc(f: $T) -> T { return f }

run :: proc(f: F5, x: sink A6) {
	g := f(f4, f4)
	h := g(f3, f3)
	fmt.println("thread", h(f2, f2)(mul, add)(6, 7), len(x.b))
}

main :: proc() {
	x: A6
	y: B6
	append(inout x.b, A5{})
	append(inout y.a, A5{})
	append(inout y.b, B5{}, B5{})
	fmt.println(count(x), count(y))
	f := pick(F5(f5))
	table := [2]F5{f5, nil}
	fmt.println(f == f5, table[1] == nil, f != nil)
	g := table[0](f4, f4)
	fmt.println(g(f3, f3)(f2, f2)(mul, add)(6, 7), g(f3, f3)(f2, f2)(add, mul)(6, 7))
	copied := clone(x)
	t := thread.spawn(run, f, sink x)
	thread.join(sink t)
	m: map[string]F5
	m["f"] = f5
	fmt.println(len(copied.b), m["f"](f4, f4)(f3, f3)(f2, f2)(mul, add)(1, 1))
}
