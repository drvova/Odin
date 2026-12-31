// expect: E0382
package m03

consume :: proc(sink buf: [dynamic]int) {}

run :: proc(cond: bool) {
	buf := make([dynamic]int, 4)
	if cond {
		consume(sink buf)
	}
	x := buf[0]
}

main :: proc() { run(true) }
