package main

import "core:fmt"

Err    :: enum { None, Bad, Worse }
Error  :: union { Err, int }
Pair   :: struct { x, y: int }
May_Be :: union { int }
Failed :: proc() -> string

one :: proc(fails: bool) -> Err { return .Bad if fails else .None }
two :: proc(fails: bool) -> (int, Err) {
	fmt.print("<two>")
	return 3, one(fails)
}
three :: proc(fails: bool) -> (int, string, Err) { return 4, "text", one(fails) }
flag  :: proc(fails: bool) -> (int, bool) { return 5, !fails }
wide  :: proc(fails: bool) -> (Pair, bool) { return Pair{6, 7}, !fails }
union_ :: proc(fails: bool) -> (int, Error) {
	if fails { return 1, 404 }
	return 8, nil
}
answer :: proc() -> string { return "a procedure" }
procedure :: proc(fails: bool) -> (int, Failed) {
	if fails { return 0, answer }
	return 9, nil
}

// The last value alone, and nothing but it.
only :: proc(at: int) -> Err {
	one(at == 0) or_return
	a := two(at == 1) or_return
	b, c := three(at == 2) or_return
	two(at == 3) or_return
	fmt.print(a, b, c, "")
	return .Worse
}

// The results before the last one stay as they are.
named :: proc(at: int) -> (n: int, s: string, e: Error) {
	n, s = 1, "first"
	n = two(at == 0) or_return
	s = "second"
	n, s = three(at == 1) or_return
	n = union_(at == 2) or_return
	return n+1, "end", nil
}

single :: proc(fails: bool) -> (e: Err) {
	e = .Worse
	two(fails) or_return
	return
}

deferred :: proc(at: int) -> (n: int, ok: bool) {
	n = 10
	defer fmt.println("outer", n, ok)
	for i in 0..<3 {
		defer fmt.print("loop", i, n, ok, "")
		if i == 1 {
			defer fmt.print("inner", n, "")
			n = flag(at == i) or_return
		}
		n += (flag(at == i+10) or_return) + (flag(at == i+20) or_return)*2
	}
	return n, true
}

convert :: proc(fails: bool) -> (x: int, ok: bool) {
	p := wide(fails) or_return
	return p.x*p.y+(wide(false) or_return).y, true
}

sum :: proc(a, b, c: int) -> int {
	fmt.print("<sum>")
	return a*100 + b*10 + c
}

everywhere :: proc(at: int) -> bool {
	xs := [3]int{1, 2, 3}
	fmt.print(sum(flag(at == 0) or_return, 1, flag(at == 1) or_return), "")
	if x := flag(at == 2) or_return; x == (flag(at == 3) or_else 0) { fmt.print("same ") }
	if (flag(at == 4) or_return) > 5 || (flag(at == 5) or_return) == 5 { fmt.print("or ") }
	if at == 6 && (flag(at == 6) or_return) == 5 { fmt.print("never ") }
	xs[(flag(at == 7) or_return)-4] = flag(at == 8) or_return
	xs[0] += flag(at == 9) or_return
	xs = {flag(at == 10) or_return, xs[0], flag(at == 11) or_return}
	y := 1 if at == 12 else flag(at == 13) or_return
	z := flag(at == 14) or_return if y == 5 else 2
	for i := flag(at == 15) or_return; i < (flag(i == at-10) or_return)+3; i += 1 { fmt.print(i, "") }
	for i in 0..<(flag(i_is(at, 20)) or_return) { xs[1] += i }
	switch flag(at == 21) or_return {
	case (flag(at == 22) or_return) + 1: fmt.print("never ")
	case 5: fmt.print("five ")
	}
	u: Error = 3
	n := u.(int) or_return
	m: May_Be
	if at == 23 { u = Err.Bad }
	n += u.(int) or_return
	if at != 24 { m = 4 }
	n += m.? or_return
	w := f64(2) * cast(f64)flag(at == 25) or_return
	flag(at == 26) or_return
	fmt.print(xs, y, z, n, w, "")
	return (flag(at == 27) or_return) == 5
}
i_is :: proc(a, b: int) -> bool { return a == b }

both :: proc(at: int) -> (a: int, b: string, e: Err) {
	a, b = named_three(at == 0) or_return
	c, d := ((three(at == 1)) or_return)
	return a+c, d, nothing(at == 2)
}
nothing :: proc(fails: bool) -> Err { return .Worse if fails else .None }
named_three :: proc(fails: bool) -> (n: int, s: string, e: Err) {
	n, s = three(fails) or_return
	return n*2, s, .None
}

callback :: proc(fails: bool) -> Failed {
	procedure(fails) or_return
	return nil
}

generic :: proc(x: $T, f: proc(T) -> (T, bool)) -> (y: T, ok: bool) {
	y = f(x) or_return
	y = f(y) or_return
	return y, true
}

small :: proc(x: int) -> (int, bool) { return x*3, x < 10 }
tiny  :: proc(x: f32) -> (f32, bool) { return x/2, x > 1 }

inlined :: proc(at: int) -> (n: int, ok: bool) {
	n = #force_inline flag(at == 0) or_return
	#force_no_inline flag(at == 1) or_return
	return n+1, true
}

// A variable or a field is looked at where it is.
Result :: struct { n: int, e: Error }
stored :: proc(at: int) -> (n: int, e: Error) {
	n, e = union_(at == 0)
	e or_return
	r := Result{n = n}
	if at == 1 { r.e = Err.Bad }
	r.e or_return
	ok := at != 2
	for i in 0..<3 {
		n, e = union_(at == i+3)
		e or_return
		n += i
	}
	n += negated(ok) or_return
	return
}
negated :: proc(ok: bool) -> (int, Error) {
	if !ok { return 0, Err.Worse }
	return 100, nil
}

main :: proc() {
	for at in 0..<3 { a, ok := inlined(at); fmt.println(a, ok) }
	for at in 0..<7 { a, e := stored(at); fmt.println(a, e) }
	for at in 0..<5 { fmt.println(only(at)) }
	for at in 0..<4 { a, b, e := named(at); fmt.println(a, b, e) }
	fmt.println(single(true), single(false))
	for at in 0..<24 { a, ok := deferred(at); fmt.println(a, ok) }
	v1, ok1 := convert(true)
	fmt.println(v1, ok1)
	v2, ok2 := convert(false)
	fmt.println(v2, ok2)
	for at in 0..<30 { fmt.println(everywhere(at)) }
	for at in 0..<4 { a, b, e := both(at); fmt.println(a, b, e) }
	fmt.println(callback(false) == nil, callback(true)())
	v3, ok3 := generic(2, small)
	fmt.println(v3, ok3)
	v4, ok4 := generic(5, small)
	fmt.println(v4, ok4)
	v5, ok5 := generic(20, small)
	fmt.println(v5, ok5)
	v6, ok6 := generic(f32(3), tiny)
	fmt.println(v6, ok6)
	v7, ok7 := generic(f32(1.5), tiny)
	fmt.println(v7, ok7)
	lit := proc(at: int) -> (r: [2]int, ok: bool) {
		r = {flag(at == 0) or_return, 1}
		r[1] = flag(at == 1) or_return
		return r, true
	}
	for at in 0..<3 { a, ok := lit(at); fmt.println(a, ok) }
}
