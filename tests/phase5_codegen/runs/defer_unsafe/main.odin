package main
import "std:fmt"
main :: proc() {
	x := 3
	defer unsafe { p := &x; fmt.println(p^) }
}
