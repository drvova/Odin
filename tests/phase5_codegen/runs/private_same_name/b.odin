package main

@(private="file") helper :: proc() -> int { return 2 }
@(private="file") Pair :: struct { b, c: int }

other :: proc() -> int {
	p := Pair{3, 4}
	assert(p.b + p.c == 7)
	return helper()
}
