// expect: E0502
package callee_may_store

add :: proc(inout list: [dynamic][]int, in buf: [dynamic]int) { append(inout list, buf[:]) }

main :: proc() {
	list: [dynamic][]int
	buf := make([dynamic]int, 4)
	add(inout list, in buf)
	append(inout buf, 1)
	n := len(list[0])
}
