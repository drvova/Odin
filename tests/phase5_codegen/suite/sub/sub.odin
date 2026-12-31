package sub

two :: proc() -> int { return 2 }

@(test)
is_two :: proc() { assert(two() == 2) }

@(test)
wrong_on_purpose :: proc() {
	x := two()
	assert(x == 3, "two is not three")
}
