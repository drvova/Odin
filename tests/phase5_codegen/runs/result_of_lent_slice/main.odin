package main
import "std:fmt"
head :: proc(inout s: []int) -> []int { s[0] = 5; return s[:1] }
main :: proc() {
	b := [3]int{1,2,3}
	v := head(inout b[:])
	fmt.println(v[0])
}
