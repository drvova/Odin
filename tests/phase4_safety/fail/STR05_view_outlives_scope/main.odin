// expect: E0597 8:10
package main

main :: proc() {
	view := ""
	{
		s := clone("inner")
		view = s[1:]
	}
	assert(view == "nner")
}
