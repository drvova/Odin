package main
import "std:fmt"
main :: proc() {
	lists: [dynamic][]int
	x := [2]int{1,2}
	append(inout lists, x[:])
	best: []int
	for s in lists { if len(s) > len(best) { best = s } }
	append(inout lists, x[:])
	fmt.println(best[0])
}
