package main
import "std:fmt"
main :: proc() {
	n := 5
	y: u8 = 1 << uint(n)
	w: u64 = 1 << uint(n) | 3
	fmt.println(y, w)
}
