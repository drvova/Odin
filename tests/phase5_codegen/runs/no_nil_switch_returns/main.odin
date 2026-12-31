package main
import "std:fmt"
V :: union #no_nil { bool, int }
g :: proc(v: V) -> int { switch x in v { case bool: return 1; case int: return x } }
main :: proc() { v: V = 4; fmt.println(g(v)) }
