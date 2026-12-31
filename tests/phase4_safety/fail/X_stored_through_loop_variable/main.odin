// expect: E0597
package stored_through_loop_variable

Row :: struct { view: []int }

main :: proc() {
	rows := make([dynamic]Row, 2)
	{
		buf := make([dynamic]int, 3)
		for inout r in rows { r.view = buf[:] }
	}
	x := rows[0].view[0]
}
