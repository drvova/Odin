package main

import "std:fmt"

// Equal signatures share one type, but not their defaults.
one :: proc(x: int, step: int = 1) -> int { return x + step }
ten :: proc(x: int, step: int = 10) -> int { return x + step }
exact :: proc(x: int, step: int) -> int { return x + step }
inferred :: proc(x := 5, label := "none") -> string { return label if x == 5 else "other" }

main :: proc() {
	fmt.println(one(0), ten(0), exact(0, 3), ten(0, step = 4))
	fmt.println(inferred(), inferred(6), inferred(label = "named"))
}
