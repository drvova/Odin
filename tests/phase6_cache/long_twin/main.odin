package main

import "std:fmt"
import "a"
import b "b_with_a_name_of_its_own"

main :: proc() { fmt.println(a.run(1), b.run(2)) }
