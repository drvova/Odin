// expect: E0133
package main

foreign import libc "system:c"
foreign libc {
	P :: struct { x: cstring, y: int }
}

main :: proc() { p: P; p.y = 2; p.x = "a" }
