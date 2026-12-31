// expect: E0597 8:5
package main

main :: proc() {
	m: map[string]int
	{
		s := clone("a long key that is on the heap")
		m[s] += 1
	}
	assert(len(m) == 1)
}
