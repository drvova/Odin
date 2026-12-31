package deep

In :: struct { v: [dynamic]int }
Mid :: struct { a, b: In }
Out :: struct { m, n: Mid }

take :: proc(sink x: In) {}
change :: proc(inout x: Mid) { x.a = In{} }

main :: proc() {
	o: Out
	append(inout o.m.a.v, 1)
	s := o.m.a.v[:]
	o.m.b = In{}
	change(inout o.n)
	assert(s[0] == 1)
}
