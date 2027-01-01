// expect: E0308
package main
U :: int
f :: proc(a: $U, s: $S/[]U) -> int { return len(s) }
main :: proc() {
	x := [2]int{1, 2}
	assert(f("q", x[:]) == 2)
}
