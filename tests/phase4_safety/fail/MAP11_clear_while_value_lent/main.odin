// expect: E0502 7:9
package main

main :: proc() {
	m := map[int][dynamic]int{1 = [dynamic]int{1}}
	for k, v in m {
		clear(inout m)
		assert(len(v) == k)
	}
}
