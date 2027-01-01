// expect: E0308
package main
Box :: struct($T: typeid) { v: struct { t: T } }
main :: proc() {
	a: Box(u32)
	b: Box(f32)
	a.v = b.v
}
