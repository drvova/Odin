// expect: E0658
package main

import "std:fmt"

main :: proc() {
	fmt.printf("%05s", "text")
	fmt.printf("%.2d", 5)
	fmt.printf("%x", "text")
	fmt.printf("%+d", 5)
}
