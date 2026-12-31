// expect: E0308 6:22
package main
main :: proc() {
	m: map[String]int
	k := clone("a")
	delete_key(inout m, sink k)
}
