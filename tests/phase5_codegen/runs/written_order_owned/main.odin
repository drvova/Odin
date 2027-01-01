package main

import "core:fmt"

// Named arguments and fields that own memory: what was made before one of them leaves is dropped, once.
Pair  :: struct { first, second: String, list: [dynamic]String }
Error :: union { String }

text :: proc(s: string, ok := true) -> (String, bool) { return clone(s), ok }
fail :: proc(s: string, ok: bool) -> (String, Error) {
	if ok { return clone(s), nil }
	return clone(s), fmt.aprintf("no %s", s)
}
join :: proc(sink a: String, b: string, sink c: String) -> String { return fmt.aprintf("%s-%s-%s", a, b, c) }

calls :: proc(at: int) -> (r: String, ok: bool) {
	one := join(c = text("c", at != 0) or_return, a = text("a", at != 1) or_return, b = text("b", at != 2) or_return)
	r = join(b = text("b", at != 3) or_return, c = sink one, a = text("a", at != 4) or_return)
	return sink r, true
}

fields :: proc(at: int) -> (p: Pair, e: Error) {
	one := Pair{list = {fail("l", at != 0) or_return, clone("m")}, second = fail("s", at != 1) or_return, first = fail("f", at != 2) or_return}
	p = Pair{second = sink one.first, first = fail("g", at != 3) or_return, list = {fail("n", at != 4) or_return}}
	return
}

// The same with a plain `return` and a loop around it.
loop :: proc(at: int) -> int {
	n := 0
	for i in 0..<6 {
		a, ok := text("x", i != at)
		if !ok { return n }
		p := Pair{second = sink a, first = clone("y") if i%2 == 0 else fmt.aprintf("%d", i)}
		if i == 4 { continue }
		n += len(join(c = sink p.first, b = p.second, a = clone("z")))
	}
	return n
}

main :: proc() {
	for at in 0..=5 {
		r, ok := calls(at)
		fmt.println(at, r, ok)
		p, e := fields(at)
		fmt.println(at, p.first, p.second, p.list, e)
		fmt.println(loop(at))
	}
}
