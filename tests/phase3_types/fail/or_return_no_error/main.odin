// expect: E0308
package main
f    :: proc() -> (int, string) { return 1, "" }
g    :: proc() -> string { _ = f() or_return; return "" }
main :: proc() { _ = g() }
