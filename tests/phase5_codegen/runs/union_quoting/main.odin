package main
import "std:fmt"
U :: union { int, string }
main :: proc() {
	u: U = "a"
	fmt.println([1]U{u})
	fmt.println(u)
}
