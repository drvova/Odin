package main
import "std:fmt"
Cur :: struct { rest: []int }
next :: proc(inout c: Cur) -> int {
	v := c.rest[0]
	c.rest = c.rest[1:]
	return v
}
main :: proc() {
	b := [3]int{1,2,3}
	c := Cur{rest = b[:]}
	fmt.println(next(inout c), next(inout c))
}
