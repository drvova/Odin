// expect: E0382
package m02

consume :: proc(sink buf: [dynamic]int) {}

main :: proc() {
	buf := make([dynamic]int, 4)
	for i in 0..<2 {
		consume(sink buf)
	}
}
