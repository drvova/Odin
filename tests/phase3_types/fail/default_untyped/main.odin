// expect: E0282
package main

nothing :: proc() {}
f :: proc(a := nil) {}
g :: proc(a := {}) {}
h :: proc(a := nothing()) {}

main :: proc() {}
