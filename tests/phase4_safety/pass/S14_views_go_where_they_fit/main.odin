// What a procedure is given ends up only in fields, and in results, whose type can hold it.
package main

import "std:fmt"

Reader :: struct {
	path:    string,
	numbers: []int,
}

Mixed :: struct {
	whole: []int,
	parts: []f64,
}

Name :: struct { text: String }

Names :: struct {
	all:   []Name,
	first: string,
}

look :: proc(inout r: Reader) { r.numbers = r.numbers[1:] }

note :: proc(inout r: Reader, s: string) { r.path = s }

whole :: proc(inout m: Mixed) -> []int { return m.whole }

// The text belongs to whoever owns the names, not to `n`.
pick :: proc(inout n: Names) { n.first = n.all[0].text }

lent :: proc(inout numbers: []int, path: string) {
	r := Reader{path, numbers[:]}
	look(inout r)
	r.numbers = nil
	numbers[0] = 4
	fmt.println(r.path, numbers)
}

main :: proc() {
	list := [2]int{1, 2}
	lent(inout list[:], "path")

	r := Reader{numbers = list[:]}
	{
		text := clone("some text on the heap")
		note(inout r, text)
		fmt.println(r.path)
		r.path = ""
	}
	fmt.println(r.numbers)

	parts := [dynamic]f64{1}
	m := Mixed{list[:], parts[:]}
	numbers := whole(inout m)
	m.parts = nil
	parts[0] = 2
	fmt.println(numbers, parts)

	names := [dynamic]Name{{clone("first")}}
	n := Names{all = names[:]}
	pick(inout n)
	n.all = nil
	fmt.println(n.first)
}
