// expect: E0004
package main

U :: union { int, bool }
main :: proc() {
	u: U = 1
	x := u.(int)
}
