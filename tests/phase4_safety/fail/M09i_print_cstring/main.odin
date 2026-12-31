// expect: E0133
package main

import "std:fmt"

foreign import libc "system:c"
foreign libc { P :: struct { x: cstring, y: int } }

main :: proc() { p: P; fmt.println(p) }
