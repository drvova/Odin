package main

N :: "a.c"
foreign import lib { N }
foreign lib { f :: proc() -> i32 --- }

main :: proc() { unsafe { f() } }
