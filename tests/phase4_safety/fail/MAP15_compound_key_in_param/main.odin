// expect: E0597 6:7
package main

tally :: proc(inout seen: map[string]int, n: int) {
	key := clone("k")
	seen[key] += n
}

main :: proc() {
	seen: map[string]int
	tally(inout seen, 1)
}
