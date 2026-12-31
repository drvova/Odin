// expect: E0061
package main

f :: proc(a: int) {}
main :: proc() {
	f(1, 2)
}
