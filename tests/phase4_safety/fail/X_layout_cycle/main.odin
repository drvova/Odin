// expect: E0391 5:11
package main
import "std:fmt"
S :: struct { pad: [len(g)]int, d: [dynamic]int }
@(rodata) g: [3]S
main :: proc() {
	a: [3]S
	append(inout a[0].d, 1)
	b := a
	for i in 0..<100 { append(inout a[0].d, i) }
	fmt.println(b[0].d[0])
}

// Borrow variant, a separate main.odin:
// S :: struct { pad: [len(g)]int, s: []int }
// @(rodata) g: [3]S
// mk :: proc() -> [3]S { v := [dynamic]int{1, 2, 3}; r: [3]S; r[0].s = v[:]; return r }
// main :: proc() { a := mk(); fmt.println(a[0].s[0]) }
