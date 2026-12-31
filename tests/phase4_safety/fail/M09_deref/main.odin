// expect: E0133
package m09

read :: proc(p: rawptr) -> int { return 0 }

main :: proc() {
	p: ^int
	x := p^
}
