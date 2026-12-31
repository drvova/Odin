// expect: E0382
package sent_to_thread

import "std:thread"

work :: proc(sink data: [dynamic]int) {}

main :: proc() {
	data := make([dynamic]int, 3)
	t := thread.spawn(work, sink data)
	append(inout data, 1)
}
