// expect: E0308
package main
f    :: proc() -> (int, bool) { return 1, true }
E    :: enum { None, Bad }
g    :: proc() -> E { f() or_return; return .Bad }
main :: proc() { _ = g() }
