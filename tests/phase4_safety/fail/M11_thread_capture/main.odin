// expect: E0277
package m11

import "std:thread"

work :: proc(inout counter: int) { counter += 1 }

main :: proc() {
	counter := 0
	t := thread.spawn(work, inout counter)
	thread.join(sink t)
}
