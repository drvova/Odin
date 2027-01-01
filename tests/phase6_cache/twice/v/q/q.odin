package q

f :: proc() -> int {
	a := [dynamic]int{1, 2}
	b := a
	return len(a) + len(b)
}
