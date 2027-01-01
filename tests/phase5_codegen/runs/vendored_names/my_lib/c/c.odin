package c

foreign import lib "y.c"
foreign lib { foo :: proc() -> i32 --- }

value :: proc() -> int { unsafe { return int(foo()) } }
