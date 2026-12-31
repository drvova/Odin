package math

VERSION :: "v1"
Pair :: struct { x, y: int }

combine :: proc(p: Pair) -> int { return p.x + p.y }
