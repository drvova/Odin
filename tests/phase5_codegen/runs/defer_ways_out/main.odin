// Ways out of a scope share the code that is deferred there. Nobody must be able to tell.
package main

import "std:fmt"
import "std:thread"

// Takes long enough for the other thread to print a line.
worker :: proc(name: int) {
	n := u32(1)
	for _ in 0..<30_000_000 {
		n ~= n << 13
		n ~= n >> 17
		n ~= n << 5
	}
	fmt.println("  thread", name, n != 0)
}

// Whoever still has the thread waits for it at the end of the scope, when what was deferred after it has run.
threads :: proc(way: int) {
	t := thread.spawn(worker, way)
	defer { fmt.println("  deferred") }
	if way == 0 { thread.join(sink t); return }
	if way == 1 { return }
	fmt.println("  end")
}

Pool :: struct { threads: [dynamic]thread.Thread, name: int }

pools :: proc() {
	for i in 0..<3 {
		p := Pool{name = i}
		append(inout p.threads, thread.spawn(worker, i))
		defer { fmt.println("  deferred") }
		if i == 0 {
			q := sink p
			fmt.println("  moved", q.name)
			continue
		}
		if i == 1 { continue }
		break
	}
}

eat :: proc(sink xs: [dynamic]int) { fmt.println("  eaten", len(xs)) }

// `p` is good for as long as `xs` is, which is until the end of its scope and not only until the first thing that is deferred there.
pointers :: proc(way: int) {
	xs := [dynamic]int{1, 2, 3}
	unsafe {
		p := raw_data(xs[:])
		defer { if way != 0 { fmt.println("  deferred", p[0], p[1], p[2]) } }
		if way == 0 { eat(sink xs); return }
		if way == 1 { return }
		fmt.println("  end")
	}
}

// One after another, and only those that were reached.
results :: proc(way: int) -> (n: int, text: String) {
	defer { n = n*10 + 1 }
	if way == 0 { return 5, clone("zero") }
	s := fmt.aprintf("way %d", way)
	defer { n = n*10 + len(s); append(inout text, '!') }
	if way == 1 { return 6, clone("one") }
	defer { if n > 6 { n = n*10 + 3 } else { text = clone("small") } }
	if way == 2 { return 7, sink text }
	n = way
	return
}

find :: proc(x: int) -> (r: int, ok: bool) { return x, x != 3 }

tries :: proc(from: int) -> (sum: int, ok: bool) {
	defer { sum += 100 }
	for i in from..<from+3 {
		defer { sum += 1 }
		v := find(i) or_return
		defer { sum += v * 10 }
		if v == 1 { continue }
		sum += find(i + 1) or_return
	}
	return sum, true
}

loops :: proc() {
	outer: for i in 0..<4 {
		defer { fmt.print(" |") }
		for j in 0..<4 {
			defer { fmt.print("", i*10+j) }
			defer { if i == j { fmt.print(" =") } }
			switch {
			case i == 1 && j == 1: continue outer
			case i == 2 && j == 2: break outer
			case j == 2:           break
			case i+j == 1:         continue
			case:
				defer { fmt.print(" d") }
				if i == 2 { break }
				fmt.print(" x")
			}
			if j == 2 { break }
		}
	}
	fmt.println()
}

nested :: proc(way: int) {
	for i in 0..<3 {
		defer {
			for j in 0..<3 {
				defer { fmt.print("", i*10+j) }
				if j == way { continue }
				if j > way { break }
				fmt.print(" .")
			}
			fmt.print(" ;")
		}
		if i == way { continue }
		if i > way { break }
	}
	fmt.println()
}

main :: proc() {
	for way in 0..<3 { fmt.println("way", way); threads(way) }
	fmt.println("pools"); pools()
	for way in 0..<3 { fmt.println("way", way); pointers(way) }
	for way in 0..<4 {
		n, text := results(way)
		fmt.println(way, n, text)
	}
	for from in 0..<5 {
		sum, ok := tries(from)
		fmt.println(from, sum, ok)
	}
	loops()
	for way in 0..<3 { nested(way) }
}
