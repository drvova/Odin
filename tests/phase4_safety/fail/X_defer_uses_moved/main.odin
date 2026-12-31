// expect: E0382
package defer_uses_moved

consume :: proc(sink buf: [dynamic]int) {}
show :: proc(in buf: [dynamic]int) {}

main :: proc() {
	buf := make([dynamic]int, 4)
	defer show(in buf)
	consume(sink buf)
}
