// expect: E0597 8:9
package main

import "std:fmt"

name :: proc(n: int) -> string {
	s := fmt.aprintf("n%d", n)
	return s
}

main :: proc() { fmt.println(name(1)) }
