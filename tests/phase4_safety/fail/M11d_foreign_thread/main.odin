// expect: E0133
package main

import "std:thread"

foreign import libc "system:c"
foreign libc { abort :: proc() --- }

main :: proc() {
	t := thread.spawn(abort)
	thread.join(sink t)
}
