// expect: E0004
package m12

Value :: union { int, f64, string }

show :: proc(v: Value) -> int {
	switch x in v {
	case int: return x
	case f64: return int(x)
	}
	return 0
}

main :: proc() { n := show(1) }
