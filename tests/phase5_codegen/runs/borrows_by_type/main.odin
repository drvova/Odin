package main
import "std:fmt"
P :: struct { v: []int }
f :: proc(inout p: P, inout n: int, v: []int) { p.v = v; n += 1 }
main :: proc() {
	x := [1]int{1}
	p: P
	n := 0
	f(inout p, inout n, x[:])
	n += 1
	fmt.println(p.v[0], n)
}
