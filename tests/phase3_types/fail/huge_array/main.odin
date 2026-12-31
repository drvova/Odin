// expect: E0308
package main
import "std:fmt"
main :: proc() { x: [1<<40]u8; fmt.println(len(x)) }
