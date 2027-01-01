// expect: E0001 6:5
package main

main :: proc() {
	y: struct { z: int }
	x, y.z := 1, 2
	_, _ = x, y
}
