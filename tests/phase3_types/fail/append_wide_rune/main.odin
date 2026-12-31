// expect: E0308 5:18
package main
main :: proc() {
	s := clone("abc")
	append(inout s, 'é')
}
