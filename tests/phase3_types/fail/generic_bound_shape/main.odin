// expect: E0308 4:39
package main
f :: proc(a: $T, b: $T/[]$E) -> int { return 1 }
main :: proc() { assert(1 == f(u8(1), 2)) }
