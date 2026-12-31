// expect: E0605
package main

main :: proc() {
	b: [dynamic]u8
	s := string(b)
	n := []int{1}
	t := string(n)
}
