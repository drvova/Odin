// expect: E0308 6:2
package main

main :: proc() {
	m := map[int]int{1 = 1}
	for inout k in m { k += 1 }
}
