package main

id :: proc(x: $T) -> T { return x }

// Each argument is checked once, or this would take 2^60 steps.
main :: proc() {
	x := id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(1))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
	y: u8 = id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(id(u8(1) + 1))))))))))))))))))))))))))))))
	assert(x == int(y)-1)
}
