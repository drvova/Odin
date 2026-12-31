// expect: E0308 6:4
package main

main :: proc() {
	m: map[string]int
	m[1] = 2
}
