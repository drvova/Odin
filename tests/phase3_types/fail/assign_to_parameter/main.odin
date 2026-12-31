// expect: E0594
package main

f :: proc(a: int) {
	a = 2
}

main :: proc() {
	f(1)
}
