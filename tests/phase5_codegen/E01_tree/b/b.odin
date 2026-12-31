package b

describe :: proc(x: int) -> int { return x * x }

apply :: proc(f: proc(x: int) -> int, x: int) -> int { return f(x) }
