// expect: E0382 9:10
package main

take :: proc(sink m: map[string]int) -> int { return len(m) }

main :: proc() {
	m := map[string]int{"a" = 1}
	take(sink m)
	println(len(m))
}

println :: proc(n: int) {}
