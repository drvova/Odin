// expect: E0308
package main
g    :: proc() -> bool { m := map[int]int{1 = 2}; m[1] or_return; return true }
main :: proc() { _ = g() }
