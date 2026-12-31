// expect: E0597 9:58
package main

import "std:strings"

main :: proc() {
	words: [dynamic]string
	{
		text := strings.to_upper("a b"); words = strings.split(text, " ")
	}
	assert(len(words) == 2)
}
