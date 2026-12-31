// expect: E0560
package main

S :: struct { a: int }
main :: proc() {
	s := S{b = 1}
}
