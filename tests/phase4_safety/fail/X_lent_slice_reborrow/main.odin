// expect: E0502
package main

head :: proc(inout s: []int) -> []int { return s[:1] }
f :: proc(inout s: []int) -> int { v := head(inout s); s[0] = 9; return v[0] }
main :: proc() { b := [3]int{1, 2, 3}; f(inout b[:]) }
