// expect: E0658
package main

f :: proc($N: int) -> int { return 1 }
main :: proc() { x := f(3) }
