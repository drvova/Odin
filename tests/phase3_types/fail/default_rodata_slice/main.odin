// expect: E0596
package main

@(rodata) table := [3]int{1, 2, 3}

bump :: proc(inout x: []int = table[:]) { x[0] += 1 }

main :: proc() { bump() }
