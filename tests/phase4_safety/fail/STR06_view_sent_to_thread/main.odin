// expect: E0277 12:21
package main

import "core:thread"

work :: proc(s: string) { assert(len(s) == 4) }

main :: proc() {
	s := clone("text")
	view: string = s
	thread.spawn(work, "text")
	thread.spawn(work, view)
}
