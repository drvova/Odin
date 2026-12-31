// expect: E0382 12:14
package main

import "std:fmt"

S :: struct { data: [dynamic]int, size: int }
take :: proc(sink s: S) { s.size = 99 }

main :: proc() {
	s := S{data = make([dynamic]int, 2), size = 4}
	take(sink s)
	fmt.println(s.size)
	s.size += 1
	fmt.println(s.size)
}
