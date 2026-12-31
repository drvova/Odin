// expect: E0507
package consume_loop_element

consume :: proc(sink buf: [dynamic]int) {}

main :: proc() {
	rows := make([dynamic][dynamic]int, 2)
	for r in rows { consume(sink r) }
}
