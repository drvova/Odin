package main
import "std:fmt"
main :: proc() {
	x := [3]int{1, 2, 3}; u: u64 = 18446744073709551615
	fmt.println(x[u])
}