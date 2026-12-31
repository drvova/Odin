// expect: E0507 6:11
package main

main :: proc() {
	m: map[int][dynamic]int
	v, ok := m[1]
}
