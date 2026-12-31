// expect: E0425
package main

main :: proc() {
	inner :: proc(a: int = missing) {}
	q := proc(n: int = missing) -> int { return n }
	x := q(1)
}
