// expect: E0308
package main

eat :: proc(sink b: [dynamic]int) {}
main :: proc() {
	b := make([dynamic]int, 1)
	eat(b)
}
