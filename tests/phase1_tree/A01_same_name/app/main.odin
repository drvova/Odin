package main

import "std:fmt"
import x "ext:a"
import z "ext:z/a"

main :: proc() { fmt.println(x.value(), z.value()) }
