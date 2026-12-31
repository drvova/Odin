// expect: E0502
package pop_during_call

pair :: proc(in row: [dynamic]int, n: int) {}

main :: proc() {
	rows := make([dynamic][dynamic]int, 1)
	pair(in rows[0], len(pop(inout rows)))
}
