package main
import "std:fmt"
main :: proc() { a := '\xff'; b := '\377'; fmt.println(int(a), int(b), '\x80' == 128) }
