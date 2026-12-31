// expect: E0502 6:29
package main

main :: proc() {
	m := map[int]int{1 = 1}
	for k, v in m { if v < 9 { m[k+1] = v+1 } }
}
