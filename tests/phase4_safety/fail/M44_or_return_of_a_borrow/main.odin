// expect: E0597
package main

E    :: union { string, int }
look :: proc(s: string) -> (int, E) { return 1, s }
f :: proc() -> E {
	l := clone("abc")
	look(l) or_return
	return nil
}
main :: proc() { _ = f() }
