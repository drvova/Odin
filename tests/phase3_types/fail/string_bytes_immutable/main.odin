// expect: E0594 6:2
package main

main :: proc() {
	s := clone("abc")
	s[0] = 'x'
}
