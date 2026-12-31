// expect: E0658
package main
import "std:fmt"
main :: proc() { fmt.printf("%d\n", "a") }
