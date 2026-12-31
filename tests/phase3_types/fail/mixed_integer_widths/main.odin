// expect: E0308
package main

main :: proc() {
	a: i32 = 1
	b: i64 = 2
	c := a + b
}
