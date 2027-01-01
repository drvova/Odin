// expect: E0001 6:2
package main

main :: proc() {
	arr: [2]int
	arr[0] :: 2
	_ = arr
}
