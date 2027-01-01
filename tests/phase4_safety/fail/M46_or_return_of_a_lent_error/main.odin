// expect: E0507
package main

E :: union { String, int }
f :: proc(e: E) -> E {
	e or_return // it still belongs to the caller
	return nil
}
main :: proc() { _ = f(clone("")) }
