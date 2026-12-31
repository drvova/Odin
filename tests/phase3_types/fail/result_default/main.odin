// expect: E0658
package main

f :: proc() -> (a: int = 5) { return }

main :: proc() { x := f() }
