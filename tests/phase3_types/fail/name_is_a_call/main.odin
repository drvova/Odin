// expect: E0001 7:2
package main

flag :: proc(i: int) -> int { return i }

main :: proc() {
	flag(0) :: 3
}
