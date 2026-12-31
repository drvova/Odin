// expect: E0609
package main

S :: struct { a: int }
main :: proc() {
	s: S
	x := s.b
}
