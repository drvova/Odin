// expect: E0308 8:9
package main

import g "f"

f :: proc() -> int {
	X :: struct { a: int, b: int }
	x: X = g.mk()
	return x.a
}

main :: proc() { _ = f() }
