// expect: E0308
package main

import "std:fmt"

main :: proc() {
	fmt.printf("%99999999999999999999d", 5)
	fmt.printf("%.101f", 5.0)
}
