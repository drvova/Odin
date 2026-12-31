// expect: E0596
package main

@(rodata) hits := 0

bump :: proc(inout x: int = hits) { x += 1 }

main :: proc() { bump() }
