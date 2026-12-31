// expect: E0594
package main

main :: proc() {
	a: [3]int
	s := a[:]
	s[0] = 1
}
