// expect: E0382
package main

E :: union { String, int }
make_text :: proc(ok: bool) -> (String, E) {
	if ok { return clone("v"), nil }
	return clone("v"), 3
}
eat :: proc(sink s: String) { assert(len(s) > 0) }

// It would return `r`, which is gone.
f :: proc() -> (r: String, e: E) {
	r = clone("x")
	eat(sink r)
	s := make_text(false) or_return
	r = sink s
	return
}
main :: proc() { _, _ = f() }
