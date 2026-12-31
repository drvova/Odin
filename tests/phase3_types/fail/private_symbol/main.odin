// expect: E0603
package main

import "a"

main :: proc() {
	x := a.hidden()
}
