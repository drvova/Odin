// expect: E0382 12:38
package main

Item :: struct { first, second: String }

consume :: proc(sink x: String) -> int { return len(x) }
read    :: proc(x: string) -> int { return len(x) }
f       :: proc(a, b: int) -> int { return a - b }

main :: proc() {
	x := clone("text")
	_ = f(b = consume(sink x), a = read(x))
}
