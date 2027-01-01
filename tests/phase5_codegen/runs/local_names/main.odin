// What is declared in a procedure is not taken for what is at the same place of a package with that name.
package main

import "std:fmt"
import g "f"

f :: proc(x: int) -> int {
	X    :: struct { a: int, s: String }
	step :: proc(x: int) -> int { return x + 2 }
	h := proc(x: int) -> int { return x + 1 }
	y := X{h(x), clone("four")}
	return step(y.a) + len(y.s)
}

main :: proc() { fmt.println(f(1), g.call(1), g.step_at218(1), g.X_at180{5}) }
