package s02

compare :: proc(in a: [dynamic]int, in b: [dynamic]int) -> bool { return len(a) == len(b) }

main :: proc() {
	buf := make([dynamic]int, 4)
	same := compare(in buf, in buf)
}
