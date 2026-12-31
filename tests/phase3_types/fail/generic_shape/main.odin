// expect: E0308 4:50
package main
f :: proc(x: $T/map[string]$V) -> int { return len(x) }
main :: proc() { n := f(map[string]int{}); n = f(map[int]int{1 = 1}) }
