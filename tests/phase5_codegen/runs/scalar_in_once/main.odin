package main

import "std:fmt"

g :: proc(inout n: int) -> int { n += 1; fmt.println("g called"); return 0 }
f :: proc(in x: int) -> int { return x }
main :: proc() { a := [2]int{7, 8}; n := 0; fmt.println(f(in a[g(inout n)])); fmt.println(n) }
