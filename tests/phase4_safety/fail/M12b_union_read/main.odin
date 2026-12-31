// expect: E0004
package m12b

Value :: union { int, f64 }

main :: proc() {
	v: Value = 1
	x := v.(int)
}
