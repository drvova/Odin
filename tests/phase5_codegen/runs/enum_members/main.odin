package main
import "std:fmt"
E :: enum { A = 5, B = A + 1, C }
main :: proc() { fmt.println(int(E.C)) }
