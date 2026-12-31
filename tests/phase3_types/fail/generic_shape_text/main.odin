// expect: E0308 4:27
package main
f :: proc(x: $T/String) -> int { return len(x) }
main :: proc() { assert(f(3) == 1) }
