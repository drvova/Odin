// expect: E0597
package slice_of_scoped_array

pick :: proc(a, b: []int) -> []int { return a if len(a) > len(b) else b }

main :: proc() {
	outer := [3]int{1, 2, 3}
	best := outer[:]
	for i in 0..<3 {
		inner := [3]int{i, i, i}
		best = pick(best, inner[:])
	}
	x := best[0]
}
