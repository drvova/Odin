package main

import "std:fmt"
import "sub"

TEXT :: #load("a.txt", string)

// The text of a file is a constant; the files of a subpackage are in reach like everything below.
main :: proc() {
	fmt.println(len(TEXT), TEXT)
	fmt.println(#load("sub/d.txt", string) == sub.TEXT, len(#load("sub/d.txt", string)))
}
