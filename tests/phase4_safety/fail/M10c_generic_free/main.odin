// expect: E0133
package main

f :: proc(in p: $T) { free(p) }
main :: proc() { unsafe { f(new(int)) } }
