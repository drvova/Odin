// expect: E0502 5:51
package main

main :: proc() {
	m := map[int]int{1 = 1}; for k in m { delete_key(inout m, k) }
}
