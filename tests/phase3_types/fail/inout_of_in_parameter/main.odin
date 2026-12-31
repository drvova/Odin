// expect: E0596
package main

bump :: proc(inout x: int) {
	x += 1
}

f :: proc(x: int) {
	bump(inout x)
}

main :: proc() {
	f(1)
}
