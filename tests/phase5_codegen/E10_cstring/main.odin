package main

import "std:c"
import "std:fmt"

foreign import text "text.c"
foreign text {
	parse_number :: proc(s: cstring, len: c.size_t, out: ^i64) -> c.int ---
	upper        :: proc(buffer: [^]u8, len: c.size_t) -> cstring ---
	name_of      :: proc(code: c.int) -> cstring ---
	length       :: proc(s: cstring) -> c.size_t ---
}

Error :: enum { None, Empty, Not_A_Digit, Too_Large }

// C reports through an out-parameter and a code; safe code only ever sees a checked pair.
number :: proc(text: []u8) -> (value: int, err: Error) {
	out: i64
	code: c.int
	unsafe { code = parse_number(cstring(raw_data(text)), uint(len(text)), &out) }
	switch code {
	case 0: return int(out), .None
	case 1: return 0, .Empty
	case 2: return 0, .Not_A_Digit
	}
	return 0, .Too_Large
}

report :: proc(text: []u8) {
	value, err := number(text)
	fmt.println(value, err)
}

main :: proc() {
	report([]u8{'1', '2', '3', '4', '5'})
	report([]u8{'1', '2', 'x'})
	report(nil)
	huge := make([dynamic]u8, 30)
	for inout digit in huge { digit = '9' }
	report(huge[:])

	// C strings with a length of their own.
	code: c.int
	out: i64
	unsafe { code = parse_number("8675309 and more", 7, &out) }
	fmt.println(code, out)

	// A NUL-terminated buffer owned by Safe Odin, viewed by C as a string.
	buffer := [dynamic]u8{'o', 'd', 'i', 'n', 0}
	unsafe {
		shout := upper(raw_data(buffer), 4)
		fmt.println(shout, length(shout), name_of(1), length(cstring(raw_data(buffer))))
	}
	fmt.println(buffer)
}
