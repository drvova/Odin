// expect: E0499 8:19
package main

swap :: proc(inout a: int, inout b: int) { t := a; a = b; b = t }

main :: proc() {
	b := make([dynamic]int, 3)
	swap(inout b[0], inout b[0])
}
