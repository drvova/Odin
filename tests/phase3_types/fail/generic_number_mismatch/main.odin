// expect: E0308 4:30
package main
pick :: proc(a, b: $T) -> T { return a if a > b else b }
main :: proc() { _ = pick(1, 2.5) }
