// expect: E0505 9:13
package main

take :: proc(sink m: map[int][dynamic]int) {}

main :: proc() {
	m := map[int][dynamic]int{1 = nil}
	for k, v in m {
		take(sink m)
		assert(len(v) == k)
		break
	}
}
