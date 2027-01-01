// expect: E0308
package main
f    :: proc() -> (int, bool) { return 1, true }
main :: proc() { _ = g() }
g    :: proc() -> bool { defer { f() or_return }; return true }
