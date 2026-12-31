// expect: E0277
package m11b

import "std:thread"

work :: proc(view: []int) {}

main :: proc() {
	buf := make([dynamic]int, 4)
	t := thread.spawn(work, buf[:])
	thread.join(sink t)
}
