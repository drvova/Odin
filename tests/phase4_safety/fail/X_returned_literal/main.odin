// expect: E0597
package returned_literal

table :: proc() -> []int { return []int{1, 2, 3} }

main :: proc() { t := table() }
