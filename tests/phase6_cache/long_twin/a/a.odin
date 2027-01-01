package a

import "lib"

Pair :: struct($A: typeid) { a: [dynamic]A, b: [dynamic]A }

run :: proc(n: int) -> int {
	x := lib.make_it(n)
	p: Pair(lib.A5)
	append(inout p.a, lib.make_it(n))
	f := lib.get()
	r := f(lib.f3, lib.f3)(lib.f2, lib.f2)(lib.f1, lib.f1)(lib.T{n}, lib.T{1})
	return lib.count(x) + 100*lib.count(p) + 1000*r.v
}
