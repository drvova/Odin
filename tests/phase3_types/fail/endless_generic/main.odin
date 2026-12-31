// expect: E0275
package main
import "std:fmt"
f :: proc(x: $T, n: int) -> int { if n == 0 { return 0 }; return f([1]T{x}, n-1) }
main :: proc() { fmt.println(f(1, 3)) }
