// expect: E0382
package m01

consume :: proc(sink buf: [dynamic]int) {}

main :: proc() {
	buf := make([dynamic]int, 4)
	consume(sink buf)
	x := buf[0]
}
