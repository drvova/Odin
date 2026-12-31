// expect: E0499 9:13
package main

swap :: proc(inout a: int, inout b: int) { t := a; a = b; b = t }

main :: proc() {
	m := map[int]int{1 = 1, 2 = 2}
	swap(inout m[1],
	     inout m[2])
}
