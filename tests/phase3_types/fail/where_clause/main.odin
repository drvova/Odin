// expect: E0658
package main
import "std:fmt"
twice :: proc(x: $T) -> T where size_of(T) == 4 { return x + x }
main :: proc() { fmt.println(twice(2)) }
