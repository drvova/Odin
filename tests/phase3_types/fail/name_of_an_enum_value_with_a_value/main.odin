// expect: E0001 4:16
package main

E :: enum { A, a.b = 4, C }

main :: proc() { assert(int(E.C) == 5) }
