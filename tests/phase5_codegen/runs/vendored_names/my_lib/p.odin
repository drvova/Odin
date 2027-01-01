package my_lib

import "c"

foreign import lib "x.c"
foreign lib { getp :: proc() -> i32 --- }

value :: proc() -> int { unsafe { return int(getp()) + at([]int{0, 10}, 1) } }
other :: proc() -> int { return c.value() }
at    :: proc(x: []$T, i: int) -> T { return x[i] }
