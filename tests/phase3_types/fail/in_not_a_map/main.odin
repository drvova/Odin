// expect: E0308 6:14
package main

main :: proc() {
	xs := []int{1, 2}
	assert(1 in xs)
}
