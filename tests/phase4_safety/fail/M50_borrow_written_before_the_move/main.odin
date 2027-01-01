// expect: E0505 11:32
package main

consume :: proc(sink x: String) -> int { return len(x) }
f       :: proc(a: int, b: string) -> int { return a + len(b) }

main :: proc() {
	x := clone("text")
	// The other way round `b` would be lent what is gone: E0382.
	_ = f(consume(clone(x)), x)
	_ = f(b = x, a = consume(sink x))
}
