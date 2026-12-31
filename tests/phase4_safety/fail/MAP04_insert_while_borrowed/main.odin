// expect: E0502 9:2
package main

total :: proc(xs: []int) -> int { return len(xs) }

main :: proc() {
	m := map[string][dynamic]int{"a" = [dynamic]int{1, 2}}
	xs := m["a"][:]
	m["b"] = [dynamic]int{3}
	total(xs)
}
