// expect: E0133 8:7
package main

foreign import libc "system:c"
foreign libc { strlen :: proc(p: uintptr) -> uint --- }

main :: proc() {
	f := strlen
	n := f(1)
}
