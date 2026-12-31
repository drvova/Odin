// A procedure that is lent a struct can move views only to where their type fits.
package main

import "std:fmt"

Reader :: struct {
	path:    string,
	numbers: []int,
	at:      int,
}

next :: proc(inout r: Reader) -> int {
	r.at += 1
	return r.numbers[r.at-1]
}

main :: proc() {
	numbers := [dynamic]int{1, 2, 3}
	r := Reader{numbers = numbers[:]}
	{
		path := clone("some/path")
		r.path = path
		fmt.println(next(inout r), r.path)
		r.path = ""
	}
	fmt.println(next(inout r), r.numbers)
}
