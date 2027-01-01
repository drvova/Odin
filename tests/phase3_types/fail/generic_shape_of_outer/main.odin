// expect: E0308
package main
outer :: proc(e: $T) -> int {
	inner :: proc(x: $T, s: $S/[]T) -> int { return len(s) }
	z := [2]T{e, e}
	return inner("q", z[:])
}
main :: proc() { assert(outer(4) == 2) }
