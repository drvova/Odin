// expect: E0001 8:2
package main

P :: struct { b: int }

main :: proc() {
	a := P{b = 2}
	a.b :: 1
	_ = a
}
