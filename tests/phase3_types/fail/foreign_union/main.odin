// expect: E0308
package main

foreign import libc "system:c"
foreign libc {
	U :: union { int }
	f :: proc(u: U) ---
}

main :: proc() {}
