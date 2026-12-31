package main

import "std:fmt"

LIMIT :: 4
MASK  :: 1 << LIMIT - 1

Color :: enum u8 { Red, Green = 5, Blue }

Point :: struct { x, y: int }

Shape :: union { Circle, Rect }
Circle :: struct { r: f64 }
Rect   :: struct { w, h: f64 }

Buffer :: struct {
	name: string,
	data: [dynamic]int,
}

@(rodata)
PRIMES := [4]int{2, 3, 5, 7}

area :: proc(s: Shape) -> f64 {
	switch v in s {
	case Circle: return 3.0 * v.r * v.r
	case Rect:   return v.w * v.h
	}
	return 0
}

rank :: proc(c: Color) -> int {
	switch c {
	case .Red:         return 0
	case .Green, .Blue: return 1
	}
	return -1
}

divmod :: proc(a, b: int) -> (q: int, r: int) {
	q = a / b
	r = a % b
	return
}

find :: proc(xs: []int, want: int) -> (int, bool) {
	for x, i in xs {
		if x == want { return i, true }
	}
	return 0, false
}

fill :: proc(inout xs: []int, value: int = 7) {
	for i in 0..<len(xs) { xs[i] = value }
}

push_all :: proc(inout b: Buffer, xs: []int) {
	for x in xs { append(inout b.data, x) }
}

main :: proc() {
	p := Point{x = 1, y = 2}
	p.x += LIMIT
	grid: [2][3]int
	grid[1][2] = p.x
	q, r := divmod(17, 5)
	i, ok := find(PRIMES[:], 5)
	b := Buffer{name = "b"}
	push_all(inout b, grid[1][:])
	fill(inout b.data[1:])
	fill(value = 9, xs = inout grid[0][:])
	c: Color = .Blue
	m: union { int } = 3
	n := m.? or_else 0
	shapes := [2]Shape{Circle{2}, Rect{w = 2, h = 3}}
	total := 0.0
	for s in shapes { total += area(s) }
	outer: for x in 0..<3 {
		for y in 0..=3 {
			if y == 2 { continue outer }
			if x == 2 { break outer }
		}
	}
	word := "yes" if ok && i == 2 else "no"
	when ODIN_OS == .Windows { word = "windows" }
	fmt.println(q, r, rank(c), n, total, word, MASK, b.data[0], u8(200) + u8(MASK))
}
