// expect: E0499
package grow_while_iterating

main :: proc() {
	buf := make([dynamic]int, 4)
	for inout x in buf { append(inout buf, x) }
}
