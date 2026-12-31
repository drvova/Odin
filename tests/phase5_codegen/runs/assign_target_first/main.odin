package main
import "std:fmt"
f :: proc(s: string) -> int { fmt.println(s); return 0 }
main :: proc() {
	a := [3]int{10, 20, 30}
	a[f("lhs")] = f("rhs")
	a[f("lhs")] += f("rhs")
	fmt.println(a)
}
