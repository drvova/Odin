package math

VERSION :: "v2"
Pair :: struct { x, y: int, scale: int }

// Same name, same signature, different layout and behaviour than the other `math`.
combine :: proc(p: Pair) -> int { return p.x * p.y + p.scale }
