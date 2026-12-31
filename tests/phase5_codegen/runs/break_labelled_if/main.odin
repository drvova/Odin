package main
import "std:fmt"
main :: proc() {
	x := 1
	lab: if x == 1 { if x > 0 { break lab }; fmt.println("no") }
	fmt.println("yes")
}
