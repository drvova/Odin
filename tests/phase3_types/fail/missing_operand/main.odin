// expect: E0001
package main
import "std:fmt"
main :: proc() { x: [1<<]u8; fmt.println(len(x)) }
