package main

import "std:fmt"
import "std:strings"

Person :: struct { name: String, age: int }

greeting :: proc(name: string) -> String { return fmt.aprintf("Hello, %s!", name) }
length   :: proc(s: string) -> int { return len(s) }
shout    :: proc(inout s: String) { append(inout s, '!', '!') }
longest  :: proc(a, b: string) -> string { return a if len(a) >= len(b) else b }
first    :: proc(p: Person) -> string { return p.name[:1] }

pass :: proc(sink s: String) -> String { return s }
drop :: proc(sink s: String) {}

maybe :: proc(give: bool) -> (text: String, ok: bool) {
	if !give { return String{}, false }
	return clone("given"), true
}

main :: proc() {
	s := greeting("world")
	fmt.println(s, len(s), length(s), length(in s), s[0], s[7:], s[len(s)-1])

	// Views cost nothing and follow the text.
	view: string = s
	word := strings.trim_suffix(view[7:], "!")
	fmt.println(word, longest(word, s), strings.has_prefix(s, "Hello"))
	shout(inout s)
	fmt.println(s)

	// Comparison and choice, whoever owns the text.
	t := clone(s)
	fmt.println(s == t, s == "Hello", "a" < s, s != t, t > "Hello")
	switch s {
	case "no": fmt.println("wrong")
	case "Hello, world!!!": fmt.println("found")
	}

	// Moved, replaced, returned.
	t = pass(sink s)
	s = clone("new")
	drop(greeting("nobody"))
	fmt.println(s, t)
	if len(t) > 3 { drop(sink t) } else { fmt.println(t) }
	got, ok := maybe(true)
	none, not_ok := maybe(false)
	fmt.println(got, ok, len(none), not_ok)

	// To bytes and back, without a copy.
	bytes := ([dynamic]u8)(sink s)
	bytes[0] = 'N'
	append(inout bytes, '?')
	s = String(sink bytes)
	fmt.println(s)

	// In structs, arrays and loops.
	people: [dynamic]Person
	for name, i in ([]string{"Ann", "Bob", "Cy"}) { append(inout people, Person{clone(name), 30+i}) }
	for inout p in people { append(inout p.name, '.'); p.age += 1 }
	fmt.println(people, first(people[1]))
	copies := clone(people)
	people[0].name = clone("Zed")
	fmt.println(people[0], copies[0])
	lines: [dynamic]String
	for i in 0..<100 { append(inout lines, fmt.aprintf("%03d", i)) }
	joined := ""
	kept: String
	for line in lines { if strings.has_suffix(line, "99") { kept = clone(line) } }
	joined = kept
	fmt.println(joined, len(lines))

	// What std:strings makes is owned; what it takes apart is a view.
	made := strings.concatenate({"a", s, "b"})
	upper := strings.to_upper(made)
	parts := strings.split("x,y,z", ",")
	fmt.println(made, upper, strings.join(parts[:], "+"), strings.repeat("ab", 3), strings.to_lower(upper))
	b: strings.Builder
	for i in 0..<3 { fmt.sbprint(inout b, i, "") }
	fmt.println(strings.to_string(b), len(strings.to_string(b)))
	text := strings.finish(sink b)
	fmt.println(strings.trim_space(text))

	// A temporary is freed when its statement ends; a leaked text never.
	total := 0
	for i in 0..<1000 { total += len(fmt.aprint("temporary", i)) }
	fmt.println(total)
	forever := strings.leak(fmt.aprint("kept", 1))
	nothing := strings.leak(String{})
	fmt.println(forever, nothing == "")

	empty: String
	fmt.println(len(empty), empty == "", clone(empty) == "", empty[:] == "", String("") == empty)
	defer fmt.println(kept)
	kept = fmt.aprint("at", "the", "end")
}
