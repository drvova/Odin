// expect: E0308
package main

foreign import libc "system:c"
foreign libc {
	P :: struct { s: string }
	f :: proc(p: ^P, q: proc(p: P)) ---
}

main :: proc() {}
