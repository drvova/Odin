// expect: E0308
package missing_return

sign :: proc(x: int) -> int {
	if x > 0 { return 1 }
	if x < 0 { return -1 }
}

main :: proc() {}
