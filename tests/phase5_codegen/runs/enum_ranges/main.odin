package main
import "std:fmt"
E :: enum { A, B, C }
f :: proc(e: E) -> int { switch e { case .A..=.B: return 1; case .C: return 3 }; return 0 }
main :: proc() { fmt.println(f(.B)) }
