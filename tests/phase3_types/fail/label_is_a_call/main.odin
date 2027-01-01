// expect: E0001 7:2
package main

flag :: proc(i: int) -> bool { return i == 0 }

main :: proc() {
	flag(0): for _ in 0..<2 { break }
}
