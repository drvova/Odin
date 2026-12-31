// expect: E0658 5:17
package main
main :: proc() {
	s := clone("aé")
	for inout c in s { c = 1 }
}
