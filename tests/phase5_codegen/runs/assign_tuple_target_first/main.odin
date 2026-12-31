package main

import "std:fmt"

pair :: proc(inout i: int) -> (int, int) { i = 2; return 50, 60 }
one :: proc(inout i: int) -> int { i = 2; return 50 }
say :: proc(s: string, i: int) -> int { fmt.println(s); return i }
made :: proc() -> ([dynamic]int, int) { fmt.println("call"); return make([dynamic]int, 2), 7 }

main :: proc() {
	a, b: [3]int
	x, y, i, j := 0, 0, 0, 0
	a[i], x = one(inout i), 60
	b[j], y = pair(inout j)
	fmt.println(a, b, x, y)
	owned: [2]struct { list: [dynamic]int, n: int }
	owned[say("left", 1)].list, owned[say("right", 0)].n = made()
	fmt.println(len(owned[1].list), owned[0].n)
}
