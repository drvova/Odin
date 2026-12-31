package main

import "std:fmt"
import "std:mem"
import "std:strings"

Id :: distinct u32
Meters :: distinct f64

build :: proc(n: int) -> strings.Builder {
	b := strings.builder_make()
	for i in 0..<n {
		if i > 0 { strings.write_string(inout b, ", ") }
		fmt.sbprint(inout b, i*i)
	}
	return b
}

main :: proc() {
	// Building.
	b := build(5)
	strings.write_byte(inout b, '!')
	strings.write_rune(inout b, 'é')
	strings.write_rune(inout b, '\U0001F600')
	kept := clone(strings.to_string(in b))
	clear(inout b.buf)
	strings.write_bytes(inout b, []u8{'a', 'b'})
	fmt.println(kept, len(kept), strings.to_string(b))
	fmt.println(strings.join([]string{"a", "", "c"}, "-"), strings.concatenate([]string{"x", "yz"}), strings.repeat("ab", 3), strings.repeat("ab", 0) == "")
	long := strings.builder_make()
	for _ in 0..<1000 { strings.write_string(inout long, "0123456789") }
	fmt.println(len(long.buf), strings.count(strings.to_string(long), "90"))

	// Searching.
	path := "src/library/strings.odin"
	fmt.println(strings.index(path, "/"), strings.last_index(path, "/"), strings.index_byte(path, '.'), strings.last_index_byte(path, 'q'))
	fmt.println(strings.index(path, ""), strings.index("", "x"), strings.last_index("aaa", "aa"), strings.index_any(path, "./"), strings.last_index_any(path, "./"))
	fmt.println(strings.contains(path, "library"), strings.has_prefix(path, "src/"), strings.has_suffix(path, ".c"), strings.has_prefix("a", "ab"))
	fmt.println(strings.equal_fold("Main.ODIN", "main.odin"), strings.compare("a", "b"), strings.compare("b", "a"), strings.compare("", ""))

	// Taking apart.
	fmt.println(strings.split("a,b,,c", ","), strings.split("abc", ""), strings.split("", ","))
	fmt.println(strings.split_lines("one\r\ntwo\n"))
	fmt.println(strings.trim_space(" \t x y \n"), strings.trim_prefix(path, "src/"), strings.trim_suffix(path, ".odin"), strings.trim("xxhixx", "x"), strings.trim_space("  ") == "")
	replaced, any := strings.replace_all("a.b.c", ".", "::")
	fmt.println(replaced, any)
	same, changed := strings.replace_all("abc", "x", "y")
	fmt.println(same, changed, strings.to_upper("Hello, é"), strings.to_lower("ABC z"))

	// Numbers.
	for text in ([]string{"42", "-7", "+3", "", "-", "4x", "9223372036854775807", "-9223372036854775808", "9223372036854775808", "-9223372036854775809", "99999999999999999999"}) {
		value, ok := strings.parse_int(text)
		fmt.println(text, value, ok)
	}

	// Runes, valid ones and otherwise.
	for text in ([]string{"a", "é", "€", "\U0001F600", "\x80", "\xc3", "\xe0\x80\x80", "\xed\xa0\x80", "\xf5", ""}) {
		r, size := strings.decode_rune(text)
		fmt.println(int(r), size)
	}

	// Bytes.
	bytes := strings.to_bytes("hello")
	other := make([dynamic]u8, 3)
	fmt.println(mem.copy(inout other[:], bytes[1:]), string(other[:]), mem.equal(bytes[1:4], other[:]), mem.compare(bytes[:], other[:]) > 0)
	mem.fill(inout bytes[1:3], '*')
	fmt.println(string(bytes[:]), mem.hash(bytes[:]), mem.compare(nil, nil), mem.equal(nil, bytes[:0]))
	mem.zero(inout bytes[:])
	fmt.println(bytes)
	numbers := []int{1, 2, 3}
	copied: [2]int
	fmt.println(mem.copy_items(inout copied[:], numbers), copied)

	// Distinct types.
	id := Id(7)
	id += 1
	fmt.println(id, u32(id)*2, Meters(1.5)+2, clamp(12, 0, 10), clamp(-1.5, 0, 1), clamp(int(id), 1, 9))
}
