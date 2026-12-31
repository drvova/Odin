// expect: E0382
package two_defers

consume :: proc(sink buf: [dynamic]int) {}

main :: proc() {
	buf := make([dynamic]int, 3)
	defer consume(sink buf)
	defer consume(sink buf)
}
