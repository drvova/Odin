// expect: E0308
package main

main :: proc() {
	x := 1
	y := (inout x)
}
