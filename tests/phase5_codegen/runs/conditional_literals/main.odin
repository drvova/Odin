package main
import "std:fmt"
main :: proc() {
	n := 4
	s := []int{1, 2} if n > 3 else []int{3}
	fmt.println(s)
}
