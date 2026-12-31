package main

import "std:fmt"
import "a"
import "b"

main :: proc() {
	fmt.println(a.value(), b.value())
}
