// expect: E0308
package main

bump :: proc(inout x: int) { x += 1 }
main :: proc() {
	x := 1
	bump(x)
}
