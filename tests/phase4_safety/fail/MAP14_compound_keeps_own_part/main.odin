// expect: E0597 7:10
package main

Words :: struct { first: String, count: map[string]int }

tally :: proc(inout w: Words) {
	w.count[w.first] += 1
}

main :: proc() {
	w := Words{first = "a"}
	tally(inout w)
}
