// drops in run: 3
// prints: 1 2 | 2 | 3 | 1 3 | 2 1
package main

import "std:fmt"

Pair :: struct { a, b: [dynamic]int }

eat :: proc(sink xs: [dynamic]int) -> int { return len(xs) }

replace :: proc(inout xs: [dynamic]int, again: bool) {
	if again { n := eat(sink xs); xs = make([dynamic]int, n+1) } else { append(inout xs, 1) }
}

run :: proc() {
	xs := make([dynamic]int, 1)
	n := eat(sink xs)
	xs = make([dynamic]int, 2)
	fmt.print(n, len(xs), "| ")
	if n == 1 { n = eat(sink xs); xs = make([dynamic]int, n) }
	fmt.print(len(xs), "| ")
	total := 0
	for i in 0..<3 {
		total += eat(sink xs)
		if i == 1 { xs = nil; continue }
		xs = make([dynamic]int, 1)
	}
	fmt.print(total, "| ")
	replace(inout xs, false)
	p := Pair{a = make([dynamic]int, 1)}
	n = eat(sink p.a)
	p.a = make([dynamic]int, 3)
	q := p
	fmt.print(n, len(q.a), "| ")
	p.a = make([dynamic]int, 1)
	p.b = make([dynamic]int, 1)
	r := p
	fmt.println(len(xs), len(r.b))
}

main :: proc() { run() }
