package main

import "std:fmt"
import "checksum"
import "legacy"

main :: proc() {
	data := [dynamic]u8{1, 2, 3, 250}
	fmt.println("checksum:", checksum.of(data[:]))
	fmt.println("legacy:", legacy.of(data[:])) // its C code exports the same symbol
	fmt.println("untouched:", data)
}
