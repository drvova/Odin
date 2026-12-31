// expect: E0308 4:16
package main
foreign import libc "system:c"
foreign libc { abs :: proc(n: i32) -> i32 { return 77 } }
main :: proc() {}
