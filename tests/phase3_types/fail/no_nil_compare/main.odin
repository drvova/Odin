// expect: E0369
package main

U :: union #no_nil { int, string }
main :: proc() { u := U(1); assert(u == {}) }
