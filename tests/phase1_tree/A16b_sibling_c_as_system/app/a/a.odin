package a

foreign import lib "system:c"
foreign lib { f :: proc() -> i32 --- }

value :: proc() -> int { unsafe { return int(f()) } }
