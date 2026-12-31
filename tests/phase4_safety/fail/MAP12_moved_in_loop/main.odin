// expect: E0382 7:45
package main

take :: proc(sink m: map[int]int) {}

main :: proc() {
	m: map[int]int; for _ in 0..<2 { take(sink m) }
}
