package main

import "core:fmt"

// The argument that is written first has run when a later one panics, although it is the last parameter.
Item :: struct { a, b: String }

say  :: proc(s: string) -> String { fmt.println(s); return clone(s) }
pick :: proc(s: string, i: int) -> String { words := [2]string{"none", s}; fmt.println(s); return clone(words[i]) }
take :: proc(sink a, b: String, sink item: Item) -> int { return len(a) + len(b) + len(item.a) }

main :: proc() {
	two := 2
	fmt.println(take(item = Item{b = say("field"), a = say("field of the first")}, b = say("second"), a = pick("third", two)))
}
