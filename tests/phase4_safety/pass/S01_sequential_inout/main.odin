package s01

bump :: proc(inout buf: [dynamic]int) { buf[0] += 1 }

main :: proc() {
	buf := make([dynamic]int, 4)
	bump(inout buf)
	bump(inout buf)
}
