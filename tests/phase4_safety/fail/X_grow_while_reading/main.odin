// expect: E0502
package grow_while_reading

main :: proc() {
	buf := make([dynamic]int, 4)
	for x in buf { append(inout buf, x) }
}
