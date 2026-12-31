package main
import "std:fmt"
@(rodata) h := proc() -> int { return 1 }
g :: proc($T: typeid, f: proc() -> int = proc() -> int { return int(max(T)) }) -> int { return f() }
main :: proc() { fmt.println(h(), k(), g(u8), g(u16)) }
