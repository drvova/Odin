// expect: E0382
package main

E :: union { String, int }
make_text :: proc(ok: bool) -> (String, E) {
	if ok { return clone("v"), nil }
	return clone("v"), 3
}
eat :: proc(sink s: String) { assert(len(s) > 0) }

both :: proc(sink a, b: String) -> E {
	assert(a != b)
	return nil
}
f :: proc(sink s: String) -> E {
	both(sink s, make_text(true) or_return) or_return
	eat(sink s)
	return nil
}
main :: proc() { _ = f(clone("")) }
