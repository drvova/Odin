package s04

import "std:c"

foreign import libc "system:c"
foreign libc {
	abs :: proc(x: c.int) -> c.int ---
}

main :: proc() {
	r: c.int
	unsafe { r = abs(-3) }
}
