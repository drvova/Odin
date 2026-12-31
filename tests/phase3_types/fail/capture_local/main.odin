// expect: E0434
package main

main :: proc() {
	x := 1
	f := proc() -> int {
		return x
	}
}
