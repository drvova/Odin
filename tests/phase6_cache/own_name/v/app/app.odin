package main

import "odin"

T :: odin.T

sum  :: proc() -> int { return odin.get() + 5 }
list :: proc() -> [dynamic]T { return [dynamic]T{T{1}} }

main :: proc() {}
