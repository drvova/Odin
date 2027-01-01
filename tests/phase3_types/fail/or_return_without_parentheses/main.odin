// expect: E0001
package main
f :: proc() -> (int, bool) { return 1, true }
g :: proc() -> bool { x := f() or_return + 1; return x == 2 }
main :: proc() { _ = g() }
