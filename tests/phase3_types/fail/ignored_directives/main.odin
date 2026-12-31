// expect: E0658
package main
import "std:fmt"
quit :: proc() -> ! { for {} }
Bits :: struct #raw_union { a: int, b: f64 }
by_ptr :: proc(#by_ptr x: [4]int) -> int { return x[0] }
main :: proc() { fmt.println(by_ptr({1, 2, 3, 4})) }
