package main

import "std:fmt"
import "a"
import "deep:inner"

main :: proc() { fmt.println(inner.secret(), a.value()) }
