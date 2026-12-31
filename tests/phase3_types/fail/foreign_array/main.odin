// expect: E0308
package main

foreign import libc "system:c"
foreign libc {
	f :: proc(a: [3]i32) ---
}

main :: proc() {}
