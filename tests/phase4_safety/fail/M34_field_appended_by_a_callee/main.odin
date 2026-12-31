// expect: E0597
package main

import "std:fmt"

Lexer :: struct { all: [dynamic]string, word: string }

push :: proc(inout l: Lexer) { append(inout l.all, l.word) }

main :: proc() {
	l: Lexer
	{
		text := clone("some text on the heap")
		l.word = text
		push(inout l)
		l.word = ""
	}
	fmt.println(l.all[0])
}
