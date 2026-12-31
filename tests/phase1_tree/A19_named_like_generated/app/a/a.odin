package a

foreign import lib "foreign.c"
foreign lib { f :: proc() -> i32 --- }

value :: proc() -> int { unsafe { return int(f()) } }
