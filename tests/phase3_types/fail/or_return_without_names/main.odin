// expect: E0308
package main
f    :: proc() -> (int, bool) { return 1, true }
g    :: proc() -> (int, bool) { return f() or_return, true }
main :: proc() { _, _ = g() }
