// expect: E0596
package main

fill :: proc(inout s: []int) {}
main :: proc() {
	a: [3]int
	s := a[:]
	fill(inout s)
}
