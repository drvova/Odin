// expect: E0597
package store_local_in_param

keep :: proc(inout list: [dynamic][]int) {
	buf := make([dynamic]int, 4)
	append(inout list, buf[:])
}

main :: proc() {}
