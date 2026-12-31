// expect: E0308 6:11
package main

main :: proc() {
	m: map[string]int
	m["a"] = "b"
}
