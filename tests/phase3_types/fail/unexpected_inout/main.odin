// expect: E0308
package main

show :: proc(in x: int) {}
main :: proc() {
	x := 1
	show(inout x)
}
