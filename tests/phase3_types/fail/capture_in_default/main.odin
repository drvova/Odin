// expect: E0434
package main
import "std:fmt"
main :: proc() {
	x := 41
	inner :: proc(a := x) -> int { return a }
	lit := proc() -> int { return inner() }
	fmt.println(inner(), lit())
}
