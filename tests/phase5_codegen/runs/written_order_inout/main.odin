package main

import "core:fmt"

// The places that `inout` arguments name are found in written order too, and so are the borrows of them.
at   :: proc(s: string, i: int) -> int { fmt.print(s, ""); return i }
set  :: proc(inout a: int, v: int, inout b: int) { a = v; b = v + 1 }
move :: proc(sink from: String, inout to: [dynamic]String, n: int) { append(inout to, sink from); fmt.println(n, len(to)) }

main :: proc() {
	xs := [3]int{}
	ys := [3]int{}
	set(b = inout ys[at("b", 2)], v = at("v", 5), a = inout xs[at("a", 1)])
	fmt.println(xs, ys)
	list: [dynamic]String
	move(n = len(list), to = inout list, from = clone("one"))
	move(to = inout list, from = clone("two"), n = at("n", 7))
	fmt.println(list)
}
