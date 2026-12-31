// expect: E0133 9:29
package main

foreign import libc "system:c"
foreign libc {
	P :: struct { x: ^int, y: int }
}

main :: proc() { p: P; q := p.x }
