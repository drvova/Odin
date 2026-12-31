package suite

import "sub"

double :: proc(x: int) -> int { return 2 * x }

@(test)
doubles :: proc() { assert(double(4) == 8) }

@(test)
uses_sub :: proc() {
	buf := make([dynamic]int, 3)
	assert(sub.two() + len(buf) == 5, "sum")
}
