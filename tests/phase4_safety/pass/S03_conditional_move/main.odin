package s03

consume :: proc(sink buf: [dynamic]int) {}

run :: proc(cond: bool) {
	buf := make([dynamic]int, 4)
	if cond {
		consume(sink buf)
	}
}

main :: proc() { run(true) }
