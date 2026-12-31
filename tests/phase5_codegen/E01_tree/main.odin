package main

import "std:fmt"
import "a"
import "b"

main :: proc() {
	fmt.println("a:", a.describe(20))
	fmt.println("b:", b.describe(20))
	// `a` and `b` cannot see each other: their parent hands `b` what `a` can do.
	fmt.println("wired:", b.apply(a.twice, 21))
}
