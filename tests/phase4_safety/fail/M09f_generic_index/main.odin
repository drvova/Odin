// expect: E0133
package main

f :: proc(in p: $T) -> int { return p[1] }
main :: proc() { unsafe { x := [2]int{1, 2}; f(([^]int)(&x[0])) } }
