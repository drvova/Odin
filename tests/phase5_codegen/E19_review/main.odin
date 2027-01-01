package main

import "std:fmt"
import "std:strings"

// Built-in procedures keep their meaning under another name.
say :: fmt.println
bad :: fmt.eprint
text :: fmt.aprintf
println :: fmt.print
boxed :: new_clone

Buf :: struct { buf: [dynamic]u8 }

bump :: proc(inout n: int) -> int { n += 1; return n }
user :: proc(inout b: Buf, n: int) { append(inout b.buf, u8(n)) }
first :: proc(inout xs: []int, n: int) { xs[0] = n }

Wide :: enum u64 { A }

base :: proc() -> int { return 4 }
twice :: proc(a: int = base(), b := base()) -> int { return a+b }

tail :: proc(inout s: string = "hello"[1:]) -> string { old := s; return old }
tailed :: proc(n: int) -> int { t := tail(); say(t); return n }
count :: proc(n: int, visit: proc(n: int) = proc(n: int) { say(n); if n > 0 { count(n-1) } }) { visit(n) }

N :: clamp(9, 1, 4)
@(rodata) limit := clamp(5, 1, 3)

main :: proc() {
	say("one"); say("two")
	bad("")
	say(text("%d|", 7))
	println("p"); println("q\n")
	unsafe { p := boxed(5); say(p^); free(p) }

	// Arguments are evaluated from left to right, the place to write to among them.
	xs: [4]Buf
	i := 0
	user(inout xs[bump(inout i)], bump(inout i))
	i = 0
	fmt.sbprint(inout xs[bump(inout i)], bump(inout i))
	i = 0
	append(inout xs[bump(inout i)].buf, u8(bump(inout i)))
	say(xs)
	ys := [4]int{0, 0, 0, 0}
	i = 0
	first(inout ys[bump(inout i):], bump(inout i))
	say(ys)
	zs: [dynamic]int
	append(inout zs, len(zs), len(zs))
	say(zs)

	// Numbers print as in Odin.
	zero := 0.0
	nan := zero/zero
	fmt.printfln("[%08f] [%08f] [%08.1f] [%06.1f]", nan, 1/zero, -1/zero, -2.5)
	single: f32 = -1e20
	say(1234567.0, f64(1e15), 0.00001, 0.0001, 123456.5, single)
	fmt.printfln("%.2v %.3v %.6v", 2.25, 99.995, 1.0e20)
	say([]string{"a\"b\n\\\x01é"})
	e := Wide(18446744073709551615)
	fmt.printfln("%d %v %v", e, e, Wide.A)

	small: [clamp(9, 1, 4)]int
	single = clamp(5, 0, 1)
	say(len(small), single, N, limit, clamp(nan, 0, 1), clamp(bump(inout i), bump(inout i), bump(inout i)))
	unsafe { x := 5; q: rawptr = &x; say(q == &x, &x != q) }
	say(twice(), twice(1), twice(b = 2))
	say(strings.repeat("ab", 2))
	say(tailed(3))
	count(2)
	say(min(1, nan), max(nan, 1), clamp(1.5, nan, 2))
	say(5.9604644775390625e-08)
	say([]string{"\xff\x1b\xc3", "\u0085", "\xed\xa0\x80"})
}
