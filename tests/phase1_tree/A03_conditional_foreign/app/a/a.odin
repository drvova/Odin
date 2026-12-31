package a

when ODIN_OS == .Windows { foreign import lib "../b/b.c" } else { foreign import lib "../b/b.c" }

foreign lib { f :: proc() -> i32 --- }

value :: proc() -> int { unsafe { return int(f()) } }
