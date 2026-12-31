package main
import "std:fmt"
View :: union { int, []int }
main :: proc() {
	buf := make([dynamic]int, 2)
	v: View = buf[:]
	n := 0
	for i in 0..<3 {
		if s, ok := v.([]int); ok { n += len(s) }
		v = 0
		append(inout buf, 1)
	}
	fmt.println(n, len(buf))
}
