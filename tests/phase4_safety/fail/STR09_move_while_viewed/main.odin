// expect: E0505 9:12
package main

take :: proc(sink s: String) {}

main :: proc() {
	s := clone("text")
	view := s[1:]
	take(sink s)
	assert(view == "ext")
}
