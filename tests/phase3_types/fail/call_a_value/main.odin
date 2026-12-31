// expect: E0618
package main

main :: proc() {
	x := 1
	x()
}
