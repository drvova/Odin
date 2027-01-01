// expect: E0308
package main
f :: proc() -> (int, bool) { return 1, true }
x := f() or_return
main :: proc() {}
