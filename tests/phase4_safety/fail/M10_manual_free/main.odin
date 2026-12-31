// expect: E0133
package m10

main :: proc() {
	buf := make([dynamic]int, 4)
	delete(buf)
}
