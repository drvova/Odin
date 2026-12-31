package main
import "std:fmt"
f :: proc() -> (a: int, _: bool) { a = 5; return a, true }
main :: proc() { x, y := f(); fmt.println(x, y) }
