// expect: E0502 7:9
package main

main :: proc() {
	s := clone("text")
	view: string = s
	append(inout s, '!')
	assert(view == "text")
}
