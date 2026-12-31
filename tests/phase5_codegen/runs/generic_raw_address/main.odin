package main
import "std:fmt"
id :: proc(x: $T) -> T { return x }
main :: proc() { a := 3; unsafe { p := id(&a); p^ = 4 }; fmt.println(a) }
