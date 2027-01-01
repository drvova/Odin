// expect: E0391
package main
A :: B
B :: A
main :: proc() { x: B; _ = x }
