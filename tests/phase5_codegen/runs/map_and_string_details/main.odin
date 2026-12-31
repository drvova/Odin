package main
import "std:fmt"
import "std:strings"

Set :: struct { of: map[string]struct{} }

size :: proc(x: $T/map[$K]$V) -> int { return len(x) }
fixed :: proc(x: $T/[3]$E) -> int { return len(x) }

main :: proc() {
	switch strings.to_lower("HELLO") {
	case "hello": fmt.println("hi")
	case: fmt.println("no")
	}
	switch fmt.aprint(12) { case "12": fmt.println("twelve") }

	m := map[int]int{1 = 1}
	fmt.println(cap(m) >= len(m), size(m), fixed([3]int{1, 2, 3}))
	m = nil
	fmt.println(cap(m))

	set := Set{of = {"a" = {}}}
	fmt.println(set.of, set)
	point := struct{a: int, b: int}{1, 2}
	none: struct{}
	fmt.println(point, none)
	fmt.printfln("{{ %d }} {{}} %d%%", 1, 2)

	names := map[String]int{"x" = 1, "y" = 2}
	key := clone("x")
	delete_key(inout names, in key)
	fmt.println(names, key)

	// Emptying a map that was once large is not slower than filling it was.
	big: map[int]int
	for i in 0..<1<<16 { big[i] = i }
	clear(inout big)
	sum := 0
	for i in 0..<100000 { big[i] = i; _, v := delete_key(inout big, i); sum += v }
	for i in 0..<100000 { big[i%3] += 1; if i%5 == 4 { clear(inout big) } }
	fmt.println(len(big), sum, big)
	modes()
}

count :: proc(m: map[int]int) -> int { return len(m) }
eat :: proc(sink s: String) -> int { return len(s) }

@(private)
modes :: proc() {
	m: map[int]int
	s := clone("abc")
	fmt.println(count(m = in m), eat(sink (s)))
	fmt.println(String([]u8{}), string([]u8{}), String([dynamic]u8{}), clone([]f32{}))
}
