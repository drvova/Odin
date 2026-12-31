// expect: E0507
package move_out_of_element

main :: proc() {
	rows := make([dynamic][dynamic]int, 1)
	row := rows[0]
}
