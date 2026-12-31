// expect: E0308
package main

foreign import libc "system:c"
foreign libc {
	P :: struct { x: i32 }
	f :: proc(p: P) ---
}

main :: proc() {}
