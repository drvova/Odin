// expect: E0391
package main

f :: proc(a: int = f(), b: int = f()) -> int { return a }

main :: proc() { x := f(1) }
