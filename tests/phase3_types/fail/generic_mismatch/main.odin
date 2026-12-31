// expect: E0308
package main

first :: proc(xs: []$T) -> T { return xs[0] }
main :: proc() {
	a := first(3)
}
