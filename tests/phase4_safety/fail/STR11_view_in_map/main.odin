// expect: E0597 8:8
package main

main :: proc() {
	seen: map[string]int
	for i in 0..<2 {
		key := clone("k")
		seen[key] = i
	}
	assert(len(seen) == 1)
}
