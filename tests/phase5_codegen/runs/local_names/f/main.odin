package f

X_at180 :: struct { n: int }

step_at218 :: proc(x: int) -> int { return x * 10 }

call :: proc(x: int) -> int { return h(x) }

//--------------------------------------------------------------------------------------------
@(rodata)
h: proc(x: int) -> int = proc(x: int) -> int { return x * 100 }
