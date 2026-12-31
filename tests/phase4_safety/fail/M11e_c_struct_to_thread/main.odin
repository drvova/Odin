// expect: E0277
package main

import "std:thread"

foreign import libc "system:c"
foreign libc { P :: struct { x: ^int } }

work :: proc(sink p: P) {}
main :: proc() { p: P; t := thread.spawn(work, p); thread.join(sink t) }
