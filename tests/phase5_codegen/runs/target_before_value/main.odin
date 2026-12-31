package main
import "std:fmt"
bump :: proc(inout i: int) -> int { i += 1; return i }
eat :: proc(sink c: [dynamic]int) -> int { return 1 }
main :: proc() {
	i := 0
	a := [4]int{}
	i, a[i] = 1, 5
	fmt.println(a)
	b := [4]int{}
	i = 0
	b[bump(inout i)] = i
	fmt.println(b)
	c := [4]int{}
	i = 0
	c[i] += bump(inout i)
	fmt.println(c)
	d := [dynamic]int{1}
	b[len(d)] = eat(sink d)
	fmt.println(b)
}
