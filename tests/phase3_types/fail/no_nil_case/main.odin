// expect: E0308 7:32
package main
import "std:fmt"
V :: union #no_nil { bool, int }
main :: proc() {
	v: V = true
	#partial switch x in v { case nil: fmt.println("nil"); case int: fmt.println("int") }
}

// Variant A: switch x in v { case nil: ...; case int: ...; case bool: ... }
// Variant B: U :: union #no_nil { int, f64 }   u: U = 5   fmt.println(u == {})
