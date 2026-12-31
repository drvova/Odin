package main

import "std:strings"

Index :: struct { names: [dynamic]String, at: map[string]int }

// The view of the first word lives no longer than the text it looks into.
first :: proc(text: string) -> string {
	for i in 0..<len(text) { if text[i] == ' ' { return text[:i] } }
	return text
}

count :: proc(words: []string) -> map[string]int {
	seen: map[string]int
	for w in words { seen[w] += 1 }
	return seen
}

rename :: proc(inout m: map[String][dynamic]int, from: string, sink to: String) {
	if from not_in m { return }
	_, values := delete_key(inout m, from)
	m[to] = values
}

main :: proc() {
	// A view ends before its owner changes.
	line := clone("one two")
	word := first(line)
	assert(word == "one")
	append(inout line, ' ', '3')
	assert(first(line[4:]) == "two")

	// Counting text that outlives the map.
	text := clone("a b a")
	{
		seen := count({text[0:1], text[2:3], text[4:5]})
		seen["c"] += 1
		assert(seen["a"] == 2 && len(seen) == 3)
	}
	text = "changed"

	// Lending two different values one after the other.
	m: map[String][dynamic]int
	m["x"] = {1}
	m["y"] = {2, 3}
	append(inout m["x"], len(m["y"]))
	rename(inout m, "x", "z")
	assert("x" not_in m && m["z"][1] == 2)
	for key, inout values in m { append(inout values, len(key)) }
	for key, values in m { if len(values) == 3 && key == "y" { break } }

	// What is taken out belongs to whoever takes it.
	key, values := delete_key(inout m, "z")
	clear(inout m)
	assert(key == "z" && values[2] == 1)

	// A builder gives its text away.
	b: strings.Builder
	for k in 0..<3 { strings.write_byte(inout b, 'a'+u8(k)) }
	done := strings.finish(sink b)
	switch strings.to_upper(done) {
	case "ABC":
	case: panic("not the text")
	}

	// Moved in one branch and given a new value in the other.
	s := clone("s")
	if len(done) == 3 { m[s] = nil } else { s = "t" }
	s = "again"
	assert(s == "again" && "s" in m)
}
