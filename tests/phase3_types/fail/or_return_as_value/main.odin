// expect: E0308
package main
f    :: proc() -> bool { return true }
g    :: proc() -> bool { x := f() or_return; return true }
main :: proc() { _ = g() }
