#!/usr/bin/env odin
#+build linux,   darwin // the rest have no such thing
// A file   with everything in it.

package main // trailing

import "std:fmt"
import str "std:strings"
/* block
     comment, kept   as it is
*/

LIMIT     :: 4
LONG_NAME :: 1 << 4 // a comment
RAW :: `raw
	  text   {  ( `

@(private="file") helper :: proc(a, b: int, c := 3) -> (int, bool) { return a*b+c, a < b && b != c }
@(private="file")
Kind  :: enum { A, B, C = 5, }
Point :: struct($T: typeid) { x, y: T, name: string }
Shape :: union { Point(int), ^int, []int, [4]int, [dynamic]int, map[string]int }
Record :: struct
{
	id:        int,    // the id
	long_name: string, // the name
	f:         proc(a: int) -> int,

	other: [dynamic]map[string][]int,
}

foreign import libc "system:c"
@(default_calling_convention="c")
foreign libc {
	abs :: proc "c" (x: i32) -> i32 ---
}

main :: proc() {
	x := -1; y := - -x
	z: int = x + 1
	w := x*2 + y<<3 - (x+y)*2
	v := x * 2
	ok := !(x == y) && x+1 < y || x in m
	a := [?]int{1, 2, x+1}
	b := [dynamic]int{}
	c := Record{id = 1, long_name = "a",}
	d := Record{
		id        = 1,
		long_name = "a", // named
		f         = proc(a: int) -> int { return a },
	}
	e := a[1:]
	g := a[x+1:x*2+1]
	h := x if y > 0 && x > 0 else -y
	p := &a[0]
	unsafe { p^ += 1; q := p^ }
	call(inout a, sink b, in c, n = 3)
	long := x +
		y +
		fmt.aprintf("%d",
			x, y)
	call(proc() {
		return
	}, {
		1, 2,
	})
	if x := 2; x > 1 { fmt.println("a") } else if y == 2 {}
	else
	{
		// only a comment
	}
	for ; x < 3; x += 1 {}
	for ;; { break }
	for i in 0..<len(a)-1 { continue }
	for inout e, i in a { e += i }
	outer: for x < 3 { break outer }
	switch v in s {
	case Point(int): fmt.println(v.x)
	case ^int:
		// about the body
		fmt.println(v^)

	// about the next case
	case []int,
		[dynamic]int:
		fmt.println()
	case: return
	}
	#partial switch k {
	case .A, .B: f()
	case .C:     g() // why
	}
	defer { delete(b) }
	r := cast(int)x + int(y) + transmute(int)z
	t := x.(int) or_else 3
	v := (f() or_return) + 1
	f() or_return
	u, u_ok := x.?
	for name in ([]string{"a", "b",
		"c"}) {
		fmt.println(name)
	}
	if x > 1 &&
		y > 1 {
		x = 2
	}
	n := 1. + .5 + 1e3 /* inside */ + f(/* only */) + f(x /* after */, y)
	s := "tab\t  // no comment" // a comment
	o := x \
		+ 1
	when ODIN_OS == .Linux { f() } else when ODIN_OS == .Darwin { g() }
}

// the end, without a line break
