// expect: E0658
package main

foreign import libc "system:c"
foreign libc {
	f :: proc(x: $T) ---
}

main :: proc() {}
