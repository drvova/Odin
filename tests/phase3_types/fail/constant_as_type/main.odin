// expect: E0412
package main

false :: struct($T: typeid) { x: T }
main :: proc() { s: Stack(int) }
