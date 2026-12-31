// expect: E0507 6:8
package main

main :: proc() {
	m := map[int][dynamic]int{1 = [dynamic]int{1}}
	xs := m[1]
	append(inout xs, 2)
}
