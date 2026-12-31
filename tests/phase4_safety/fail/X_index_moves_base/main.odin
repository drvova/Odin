// expect: E0499
package index_moves_base

take :: proc(inout rows: [dynamic][dynamic]int) -> int { clear(inout rows); return 0 }
set :: proc(inout x: int, y: int) { x = y }

main :: proc() {
	rows := make([dynamic][dynamic]int, 1)
	for inout x in rows[0] { x = take(inout rows) }
}
