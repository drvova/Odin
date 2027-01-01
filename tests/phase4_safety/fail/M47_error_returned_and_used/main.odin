// expect: E0382
package main

import "core:fmt"

E :: union { String, int }
// The deferred statement runs after the error was moved out of `e`.
f :: proc(sink e: E) -> E {
	defer fmt.println(e == nil)
	e or_return
	return nil
}
main :: proc() { _ = f(clone("")) }
