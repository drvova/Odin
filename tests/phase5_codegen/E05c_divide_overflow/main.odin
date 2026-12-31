package main

import "std:fmt"

divide :: proc(a, b: i64) -> i64 { return a / b }

main :: proc() {
	fmt.println(divide(min(i64), 1))
	fmt.println(divide(min(i64), -1))
}
