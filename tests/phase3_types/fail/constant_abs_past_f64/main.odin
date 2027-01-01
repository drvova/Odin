// expect: E0308
package main
main :: proc() { x: f64 = abs(1.0e308 * 10.0); _ = x }
