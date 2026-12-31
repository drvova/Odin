// expect: E0391
package main

g :: proc(x := g()) -> int { return x }
main :: proc() {}
