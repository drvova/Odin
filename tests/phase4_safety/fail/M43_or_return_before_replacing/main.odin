// expect: E0381
package main

E :: union { String, int }
make_text :: proc(ok: bool) -> (String, E) {
	if ok { return clone("v"), nil }
	return clone("v"), 3
}
eat :: proc(sink s: String) { assert(len(s) > 0) }

f :: proc(inout x: String) -> E {
	eat(sink x)
	x = make_text(false) or_return
	return nil
}
main :: proc() {
	x := clone("s")
	_ = f(inout x)
}
