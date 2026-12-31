// Text from numbers. `print`, `aprint` and `sbprint` with their variants are built into the
// compiler, which checks a format against its arguments; this is what they have no verb for.
package fmt

foreign import libc "system:c"
@(private)
foreign libc {
	strtod :: proc(text: cstring, end: ^uintptr) -> f64 ---
}

DIGITS :: "0123456789abcdefghijklmnopqrstuvwxyz"

// Appends `value` in any base from 2 to 36, with zeros in front up to `width` digits.
append_uint :: proc(inout to: [dynamic]u8, value: u64, base := 10, width := 0) {
	assert(base >= 2 && base <= 36, "the base is not between 2 and 36")
	digits: [64]u8
	names := DIGITS
	n := 0
	for rest := value; rest > 0 || n == 0; rest /= u64(base) {
		digits[n] = names[rest % u64(base)]
		n += 1
	}
	for _ in n..<width { append(inout to, '0') }
	for i := n-1; i >= 0; i -= 1 { append(inout to, digits[i]) }
}

append_int :: proc(inout to: [dynamic]u8, value: int, base := 10) {
	if value < 0 { append(inout to, '-') }
	append_uint(inout to, u64(-value) if value < 0 else u64(value), base)
}

// Two hexadecimal digits for each byte.
hex :: proc(data: []u8) -> String {
	out: [dynamic]u8
	for x in data { append_uint(inout out, u64(x), 16, 2) }
	return String(sink out)
}

// A number such as `-12.5e3`, and nothing else around it.
parse_float :: proc(s: string) -> (value: f64, ok: bool) {
	text: [dynamic]u8
	digits := 0
	for i in 0..<len(s) {
		x := s[i]
		number := x >= '0' && x <= '9'
		if number { digits += 1 }
		// Leaves out what only C understands: spaces, hexadecimal, `inf` and `nan`.
		if !number && x != '+' && x != '-' && x != '.' && x != 'e' && x != 'E' { return 0, false }
		append(inout text, x)
	}
	if digits == 0 { return 0, false }
	append(inout text, 0)
	unsafe {
		start, end := raw_data(text), uintptr(0)
		value = strtod(cstring(start), &end)
		ok = end - uintptr(start) == uintptr(len(s))
	}
	return value, ok
}
