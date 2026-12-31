// expect: E0597 6:9
package main

first :: proc() -> []int {
	m := map[string][dynamic]int{"a" = [dynamic]int{1}}
	return m["a"][:]
}

main :: proc() { first() }
