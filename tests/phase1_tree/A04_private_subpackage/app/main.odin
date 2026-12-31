package main

import "std:fmt"
import "a"
import "priv"

main :: proc() { fmt.println(a.value(), priv.value()) }
