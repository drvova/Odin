// expect: E0391
package main
A :: [dynamic]B
B :: map[string]A
main :: proc() { x: B; _ = x }
