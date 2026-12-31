package main

import "std:fmt"

main :: proc() {
	keep: string
	switch text := clone("a"); len(text) {
	case 1: keep = text
	case:
	}
	fmt.println(keep)
}
