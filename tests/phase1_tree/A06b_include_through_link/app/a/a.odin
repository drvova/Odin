package a

foreign import lib "x.c"

foreign lib { f :: proc() -> i32 --- }

value :: proc() -> int { unsafe { return int(f()) } }
