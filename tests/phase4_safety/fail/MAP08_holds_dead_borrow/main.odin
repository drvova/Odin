// expect: E0597 8:10
package main

main :: proc() {
	m: map[int][]int
	{
		xs := [dynamic]int{1, 2}
		m[1] = xs[:]
	}
	assert(len(m[1]) == 2)
}
