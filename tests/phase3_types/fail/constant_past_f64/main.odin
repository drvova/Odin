// expect: E0308 3:23
package main
main :: proc() { x := 1.0e308 * 10; _ = x }
