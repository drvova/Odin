// expect: E0502
package union_overwrite

Value :: union { int, [2]int }

reset :: proc(inout v: Value) { v = 1 }

main :: proc() {
	v: Value = [2]int{1, 2}
	switch pair in v {
	case int:
	case [2]int:
		reset(inout v)
		x := pair[0]
	}
}
