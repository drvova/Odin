package main

V :: struct { x, y: int }
swap :: proc(inout a: int, inout b: int) { t := a; a = b; b = t }

main :: proc() {
	v := [2]V{V{1, 2}, V{3, 4}}
	swap(inout v[0].x, inout v[0].y)
}
