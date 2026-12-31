package b

foreign import lib "x.c"
foreign lib { secret :: proc() -> i32 --- }

value :: proc() -> int { unsafe { return int(secret()) } }
