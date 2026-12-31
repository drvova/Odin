// expect: E0133
package m10b

release :: proc(p: rawptr) { free(p) }

main :: proc() {}
