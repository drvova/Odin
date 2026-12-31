// expect: E0308
package main

foreign import lib "lib.c"
foreign lib {
	Point :: struct { x: i32 }
	f :: proc(p: Point) ---
}

main :: proc() {}
