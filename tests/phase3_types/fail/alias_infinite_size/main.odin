// expect: E0072
package main
V :: U
U :: union { V }
main :: proc() { x: U; _ = x }
