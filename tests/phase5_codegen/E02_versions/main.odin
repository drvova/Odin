package main

import "std:fmt"
import "a"
import "b"

main :: proc() {
	fmt.println("a uses math", a.version(), "->", a.compute(6, 7))
	fmt.println("b uses math", b.version(), "->", b.compute(6, 7))
}
