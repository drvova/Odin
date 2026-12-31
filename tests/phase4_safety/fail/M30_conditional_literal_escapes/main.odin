// expect: E0597
package main

import "std:fmt"

get :: proc(yes: bool) -> []String { return []String{clone("a")} if yes else nil }

run :: proc() { fmt.println(len(get(true))) }

main :: proc() { run() }
