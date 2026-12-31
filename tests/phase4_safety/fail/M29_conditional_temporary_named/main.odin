// expect: E0597
package main

import "std:fmt"

run :: proc() {
	yes := true
	s: string = clone("a") if yes else "x"
	fmt.println(s)
}

main :: proc() { run() }
