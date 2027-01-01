// expect: E0001 6:1
package main

flag :: proc(i: int) -> int { return i }

flag(0) :: 3

main :: proc() {}
