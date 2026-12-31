// expect: E0603
package main

import "std:strings"

main :: proc() { strings.memcpy(nil, nil, 0) }
