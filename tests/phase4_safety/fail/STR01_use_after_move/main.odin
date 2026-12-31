// expect: E0382 9:9
package main

take :: proc(sink s: String) -> int { return len(s) }

main :: proc() {
	s := clone("text")
	take(sink s)
	assert(len(s) == 4)
}
