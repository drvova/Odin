// expect: E0308
package main
f    :: proc() -> (int, bool) { return 1, true }
g    :: proc(a := f() or_return) -> bool { return a == 1 }
main :: proc() { _ = g() }
