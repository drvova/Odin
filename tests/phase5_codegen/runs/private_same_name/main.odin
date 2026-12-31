package main

import "std:fmt"

@(private="file") helper :: proc() -> int { return 1 }
@(private="file") Pair :: struct { a: int }

main :: proc() { fmt.println(helper(), other(), Pair{5}) }
