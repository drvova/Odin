package main

import "core:fmt"

// What is owned when the procedure is left in the middle of a statement is dropped once, whatever it was made for.
Code    :: enum { None, Bad }
Problem :: struct { text: String, code: int }
Error   :: union { Problem, Code }
Item    :: struct { name: String, list: [dynamic]int }

text :: proc(s: string, fails := false) -> (String, Error) {
	if fails { return clone(s), Problem{fmt.aprintf("no %s", s), len(s)} }
	return clone(s), nil
}
number :: proc(n: int, fails: bool) -> (int, Error) {
	if fails { return n, Problem{fmt.aprintf("no %d", n), n} }
	return n, nil
}
flag :: proc(s: string, ok: bool) -> (String, bool) { return clone(s), ok }

join :: proc(sink a: String, b: string, sink c: String) -> String { return fmt.aprintf("%s-%s-%s", a, b, c) }

calls :: proc(at: int) -> (r: String, e: Error) {
	r = clone("start")
	r = join(text("a", at == 0) or_return, text("b", at == 1) or_return, text("c", at == 2) or_return)
	s := fmt.aprintf("%s+%s", r, text("d", at == 3) or_return)
	r = sink s
	text("dropped", at == 4) or_return
	return
}

values :: proc(at: int) -> (r: Item, list: [dynamic]String, e: Error) {
	list = {text("x", at == 0) or_return, text("y", at == 1) or_return}
	append(inout list, text("z", at == 2) or_return)
	r = Item{name = text("name", at == 3) or_return, list = {1, number(2, at == 4) or_return}}
	some := [2]String{text("p", at == 5) or_return, text("q", at == 6) or_return}
	append(inout list, clone(some[1]))
	m := map[String]String{text("k", at == 7) or_return = text("v", at == 8) or_return}
	m[text("k2", at == 9) or_return] = text("v2", at == 10) or_return
	list[number(0, at == 11) or_return] = text("new", at == 12) or_return
	for key, value in m { append(inout list, fmt.aprintf("%s=%s", key, value)) }
	one := text("one", at == 13) or_return if len(m) > 1 else text("other") or_return
	if at == 14 || (text("w", at == 15) or_return) == "w" { append(inout list, sink one) }
	return
}

view :: proc(at: int) -> (n: int, e: Error) {
	owned := text("owned", at == 0) or_return
	words := []string{"lit", owned}
	for w in words { n += len(w) }
	boxed := []String{text("first", at == 1) or_return, text("second", at == 2) or_return}
	part: string = boxed[1]
	if at == 3 || len((text("third", at == 4) or_return)) == 5 { part = boxed[0] }
	return n+len(boxed[0])+len(part), nil
}

loops :: proc(at: int) -> (out: [dynamic]String, e: Error) {
	kept := clone("kept")
	defer append(inout out, clone(kept))
	for i in 0..<3 {
		here := fmt.aprintf("here %d", i)
		defer append(inout out, fmt.aprintf("left %d", i))
		append(inout out, text(here, at == i) or_return)
	}
	for s in (list_of(at == 3) or_return) { append(inout out, clone(s)) }
	return
}
list_of :: proc(fails: bool) -> (r: [dynamic]String, e: Error) {
	append(inout r, clone("l1"))
	append(inout r, text("l2", fails) or_return)
	return
}

plain :: proc(s: string, ok: bool) -> bool {
	a, b := split(s, ok) or_return
	fmt.print(a, b, "")
	return true
}
split :: proc(s: string, ok: bool) -> (a, b: String, ok_: bool) {
	a = clone(s)
	b = flag("rest", ok) or_return
	return sink a, sink b, true
}

lend :: proc(inout out: Item, at: int) -> Error {
	out.name = text("lent", at == 0) or_return
	append(inout out.list, number(len(out.list), at == 1) or_return)
	return nil
}

take :: proc(sink i: Item, fails: bool) -> (Item, bool) { return sink i, !fails }
pass :: proc(sink i: Item, fails: bool) -> (r: Item, ok: bool) {
	r = take(sink i, fails) or_return
	append(inout r.list, 7)
	return sink r, true
}

show :: proc(e: Error) {
	switch p in e {
	case Problem: fmt.println("problem:", p.text, p.code)
	case Code:    fmt.println("code:", p)
	case nil:     fmt.println("fine")
	}
}

// An error in a variable stays there unless it is returned.
named :: proc(at: int) -> (n: int, e: Error) {
	n, e = number(1, at == 0)
	e or_return
	n += 1
	for i in 0..<3 {
		n, e = number(n+1, at == i+1)
		e or_return
		e = nil
	}
	return
}
Result :: struct { n: int, text: String, e: Error }
field :: proc(at: int) -> (left: int, e: Error) {
	r := Result{text = clone("text")}
	r.e or_return
	left = 1
	_, r.e = number(5, at == 0)
	r.e or_return
	whole := sink r
	return len(whole.text), nil
}
late :: proc(at: int) -> Error {
	e: Error
	for i in 0..<3 {
		if i == at { _, e = number(i, true) }
		e or_return
	}
	assert(e == nil)
	return nil
}
owned :: proc(sink e: Error) -> Error {
	e or_return
	e or_return
	return Code.Bad
}

main :: proc() {
	for at in 0..<5 {
		n, e := named(at)
		fmt.print(n, "")
		show(e)
	}
	for at in 0..<2 {
		n, e := field(at)
		fmt.print(n, "")
		show(e)
	}
	for at in 0..<4 { show(late(at)) }
	show(owned(nil))
	show(owned(Problem{clone("given"), 1}))
	for at in 0..<6 {
		r, e := calls(at)
		fmt.print(r, "")
		show(e)
	}
	for at in 0..<17 {
		r, list, e := values(at)
		fmt.print(r.name, r.list, list, "")
		show(e)
	}
	for at in 0..<5 {
		n, e := view(at)
		fmt.print(n, "")
		show(e)
	}
	for at in 0..<5 {
		out, e := loops(at)
		for s in out { fmt.print(s, ". ") }
		show(e)
	}
	fmt.println(plain("s", true))
	fmt.println(plain("s", false))
	i: Item
	for at in 0..<3 { show(lend(inout i, at)) }
	fmt.println(i.name, i.list)
	j, ok := pass(sink i, false)
	fmt.println(j.name, j.list, ok)
	j, ok = pass(sink j, true)
	fmt.println(len(j.name), len(j.list), ok)
}
