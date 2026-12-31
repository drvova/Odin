// expect: E0594
package main

S :: struct { a: int }

f :: proc(in s: S) {
	s.a = 2
}

main :: proc() {
	s: S
	f(in s)
}
