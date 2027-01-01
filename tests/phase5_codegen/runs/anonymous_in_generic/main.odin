package main

import "core:fmt"

// The struct or union without a name is another one for every `T`.
Box   :: struct($T: typeid) { v: struct { t: T, k: int } }
Any   :: struct($T: typeid) { v: union { int, T } }
Row   :: struct($T: typeid) { l: [dynamic]struct { t: T, n: int } }
Outer :: struct($T: typeid) { box: Box(T), deep: struct { any: Any(T), more: [2]struct { t: T } } }

pair :: proc(x: $T) -> struct { t: T, n: int } { return {t = x, n = 2} }

local :: proc(x: $T) -> T {
	Named :: struct { t: T, n: u8 }
	inner :: proc(y: $U) -> int {
		v: struct { u: U, a: int }
		v.u, v.a = y, 5
		return v.a + len([2]U{v.u, y})
	}
	n := Named{x, 1}
	v: struct { t: T }
	v.t = n.t
	fmt.println(inner(u8(1)), inner(f64(2)))
	return v.t
}

main :: proc() {
	a: Box(int)
	b: Box(u8)
	c: Box(string)
	a.v.t, b.v.t, c.v.t = 300, 7, "hello"
	a.v.k = 4
	fmt.println(a.v.t, a.v.k, b.v.t, c.v.t)
	d: Any(string)
	e: Any(u8)
	d.v, e.v = "s", u8(3)
	fmt.println(d.v, e.v)
	f: Row(int)
	append(inout f.l, {t = 7, n = 1})
	g: Row([4]int)
	append(inout g.l, {t = {1, 2, 3, 4}, n = 9})
	fmt.println(f.l[0].t, f.l[0].n, g.l[0].t, g.l[0].n)
	o: Outer(u16)
	o.deep.any.v = u16(9)
	o.deep.more[1].t = 65535
	q: Outer(f64)
	q.deep.more[1].t = 0.5
	fmt.println(o.deep.any.v, o.deep.more[1].t, q.deep.more[1].t)
	h, i := pair(300), pair("x")
	fmt.println(h.t, h.n, i.t, i.n)
	fmt.println(local(u8(1)), local("text"))
}
