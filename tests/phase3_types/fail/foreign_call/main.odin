// expect: E0133
package main

foreign import libc "system:c"

foreign libc {
	@(link_name="abs")
	abs_c :: proc(x: i32) -> i32 ---
}
main :: proc() {
	x := abs_c(-1)
}
