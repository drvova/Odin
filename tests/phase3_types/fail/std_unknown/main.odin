// expect: E0425
package main

import "std:os"
import "std:strings"

main :: proc() {
	strings.shout("x")
	os.launch()
}
