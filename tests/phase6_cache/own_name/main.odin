package main

import "std:fmt"
import "app"

main :: proc() { fmt.println(app.sum(), len(app.list())) }
