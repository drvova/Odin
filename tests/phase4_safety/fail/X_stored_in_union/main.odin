// expect: E0597
package stored_in_union

View :: union { int, []int }

main :: proc() {
	v: View
	{
		buf := make([dynamic]int, 3)
		v = buf[:]
	}
	switch x in v {
	case int:
	case []int: y := x[0]
	}
}
