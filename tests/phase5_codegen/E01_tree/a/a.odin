package a

import "sub"

twice :: proc(x: int) -> int { return 2 * x }

describe :: proc(x: int) -> int { return sub.offset(twice(x)) }
