// expect: E0133 4:37
package main

f :: proc(in p: $T) -> int { return p^ }
main :: proc() { unsafe { x := 1; f(&x) } }
