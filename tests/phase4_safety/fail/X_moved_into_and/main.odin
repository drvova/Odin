// expect: E0382
package moved_into_and

consume :: proc(sink buf: [dynamic]int) -> bool { return true }

run :: proc(a: bool) {
	buf := make([dynamic]int, 3)
	if a && consume(sink buf) { return }
	append(inout buf, 1)
}

main :: proc() { run(true) }
