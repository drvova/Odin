package a

import "math"

version :: proc() -> string { return math.VERSION }
compute :: proc(x, y: int) -> int { return math.combine(math.Pair{x = x, y = y}) }
