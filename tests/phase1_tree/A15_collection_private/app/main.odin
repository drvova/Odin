package main

import "std:fmt"
import "a"
import "self:a/inner"

main :: proc() { fmt.println(inner.secret(), a.value()) }
