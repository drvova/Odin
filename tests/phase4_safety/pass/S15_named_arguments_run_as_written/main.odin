package main

Item :: struct { first, second: String }

consume :: proc(sink x: String) -> int { return len(x) }
read    :: proc(x: string) -> int { return len(x) }
f       :: proc(a, b: int) -> int { return a - b }

main :: proc() {
	x := clone("text")
	assert(f(a = read(x), b = consume(sink x)) == 0)
	y := clone("more")
	assert(f(b = read(y), a = consume(sink y)) == 0)
	z := clone("last")
	item := Item{second = clone(z), first = sink z}
	assert(item.first == "last" && item.second == "last")
}
