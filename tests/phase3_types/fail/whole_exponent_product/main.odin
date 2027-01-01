// expect: E0308
package main
main :: proc() { x: u64 = 1e10 * 1e10; _ = x }
