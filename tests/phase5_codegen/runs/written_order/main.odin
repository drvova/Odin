package main

import "core:fmt"

// What is written first is evaluated first, whatever order parameters and fields are declared in.
// Stock Odin prints the same: tools/check_shared.sh compares them.
say :: proc(s: string, n: int) -> int { fmt.print(s, ""); return n }
all :: proc(a, b, c: int) -> int { return a*100 + b*10 + c }
pad :: proc(a: int, b := 7, c: int, d := 9) -> int { return a*1000 + b*100 + c*10 + d }
put :: proc(inout a: [1]int, v: int, inout b: [1]int) { a[0] = v; b[0] = v + 1 }
any :: proc(x, y: $T) -> T { return x - y }

Point  :: struct { x, y, z: int }
Nested :: struct { left, right: Point, n: int }

try :: proc(s: string, ok: bool) -> (int, bool) { fmt.print(s, ""); return 1, ok }

leave :: proc(at: int) -> (r: int, ok: bool) {
	r = all(c = try("c", at != 0) or_return, a = try("a", at != 1) or_return, b = try("b", at != 2) or_return)
	p := Point{z = try("z", at != 3) or_return, x = try("x", at != 4) or_return}
	return r+p.z, true
}

main :: proc() {
	fmt.println(all(a = say("a", 1), b = say("b", 2), c = say("c", 3)))
	fmt.println(all(c = say("c", 3), b = say("b", 2), a = say("a", 1)))
	fmt.println(all(b = say("b", 2), c = say("c", 3), a = say("a", 1)))
	fmt.println(all(say("first", 1), c = say("c", 3), b = say("b", 2)))
	fmt.println(pad(c = say("c", 3), a = say("a", 1)))
	fmt.println(pad(d = say("d", 4), c = say("c", 3), a = say("a", 1)))
	fmt.println(any(y = say("y", 1), x = say("x", 5)))
	fmt.println(all(c = all(c = say("cc", 1), a = 0, b = 0), b = say("b", 2), a = all(b = say("ab", 0), c = say("ac", 1), a = 0)))

	p := Point{z = say("z", 3), x = say("x", 1), y = say("y", 2)}
	fmt.println(p.x, p.y, p.z)
	p = Point{y = say("y", 5)}
	fmt.println(p.x, p.y, p.z)
	n := Nested{n = say("n", 1), right = {y = say("ry", 2), x = say("rx", 3)}, left = {z = say("lz", 4)}}
	fmt.println(n.n, n.right.x, n.right.y, n.left.z)
	s := struct { a, b: int }{b = say("b", 1), a = say("a", 2)}
	fmt.println(s.a, s.b)
	points := []Point{{y = say("0y", 1), x = say("0x", 2)}, {z = say("1z", 3), x = say("1x", 4)}}
	fmt.println(len(points), points[0].x, points[1].z)

	xs: [3][1]int
	ys: [3][1]int
	put(b = inout ys[say("yb", 2)], v = say("v", 5), a = inout xs[say("xa", 1)])
	fmt.println(xs[1][0], ys[2][0])

	f := all
	fmt.println(f(say("1", 1), say("2", 2), say("3", 3)))
	for at in 0..<6 {
		r, ok := leave(at)
		fmt.println(r, ok)
	}
}
