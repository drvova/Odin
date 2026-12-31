// expect: E0502
package main

head :: proc(inout s: []int) -> []int { return s[:1] }
main :: proc() {
	b := [3]int{1, 2, 3}
	v := head(inout b[:])
	w := b[1]
	assert(v[0] + w == 3)
}
