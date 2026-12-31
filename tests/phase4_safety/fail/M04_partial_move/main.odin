// expect: E0381
package m04

State :: struct {
	data: [dynamic]int,
	size: int,
}

consume :: proc(sink buf: [dynamic]int) {}
inspect :: proc(in s: State) -> int { return s.size }

main :: proc() {
	s := State{data = make([dynamic]int, 4), size = 4}
	consume(sink s.data)
	n := inspect(in s)
}
