// expect: E0597 7:17
package main

import "std:fmt"

main :: proc() {
	view: string = fmt.aprint("a", 1)
	fmt.println(view)
}
