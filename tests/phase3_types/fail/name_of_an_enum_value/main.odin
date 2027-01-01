// expect: E0001 4:16
package main

E :: enum { A, f(1), C }

main :: proc() { assert(int(E.C) == 2) }
