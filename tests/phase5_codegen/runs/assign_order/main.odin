package main
import "std:fmt"
main :: proc() {
	i := 0
	a := [3]int{10, 20, 30}
	i, a[i] = 2, 99
	fmt.println(i, a)
}
