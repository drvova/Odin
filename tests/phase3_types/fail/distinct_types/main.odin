// expect: E0308
package main

Id :: distinct u32
Other :: distinct u32

take :: proc(id: Id) {}

main :: proc() {
	n: u32 = 5
	id: Id = n
	take(Other(1))
	sum := Id(1) + n
	large: Id = 5000000000
}
