package main

import "std:fmt"

main :: proc() {
	fmt.println("before")
	unsafe {
		p: ^int
		fmt.println(p^)
	}
}
