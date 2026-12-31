// expect: E0308 6:14
package main

main :: proc() {
	text: string = "abc"
	s: String = text
}
