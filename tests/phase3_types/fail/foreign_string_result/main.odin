// expect: E0308
package main

foreign import libc "system:c"
foreign libc {
	f :: proc() -> string ---
}

main :: proc() {}
