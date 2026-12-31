// expect: E0597 11:36
package main

Named :: struct { name: string }

rename :: proc(inout n: Named, name: string) { n.name = name }

main :: proc() {
	n := Named{"start"}
	{
		s := clone("x"); rename(inout n, s)
	}
	assert(n.name == "x")
}
