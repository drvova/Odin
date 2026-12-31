// expect: E0658 4:3
package main
import "std:fmt"
@(init) startup :: proc() { fmt.println("init ran") }
@(deferred_none=bye) hi :: proc() { fmt.println("hi") }
bye :: proc() { fmt.println("bye") }
@(nonsense) z :: proc() {}
main :: proc() { hi(); fmt.println("main") }
