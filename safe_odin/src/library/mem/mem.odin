// Memory in bulk: whole slices filled, copied and compared by the C library.
//
// Everything here takes slices, which know their length, and the element types are bytes, so no
// call can reach outside of what it was lent.
package mem

import "std:c"

foreign import libc "system:c"
@(private)
foreign libc {
	memmove :: proc(to, from: rawptr, size: c.size_t) -> rawptr ---
	memset  :: proc(to: rawptr, value: c.int, size: c.size_t) -> rawptr ---
	memcmp  :: proc(a, b: rawptr, size: c.size_t) -> c.int ---
}

// Copies as many bytes as both slices have room for, and returns how many that is.
copy :: proc(inout to: []u8, from: []u8) -> int {
	n := min(len(to), len(from))
	if n > 0 { unsafe { memmove(raw_data(to), raw_data(from), uint(n)) } }
	return n
}

fill :: proc(inout to: []u8, value: u8) {
	if len(to) > 0 { unsafe { memset(raw_data(to), c.int(value), uint(len(to))) } }
}

zero :: proc(inout to: []u8) { fill(inout to, 0) }

// Negative, zero or positive, as `a` sorts before, with or after `b`.
compare :: proc(a, b: []u8) -> int {
	n := min(len(a), len(b))
	order: c.int
	if n > 0 { unsafe { order = memcmp(raw_data(a), raw_data(b), uint(n)) } }
	return int(order) if order != 0 else len(a) - len(b)
}

equal :: proc(a, b: []u8) -> bool { return len(a) == len(b) && compare(a, b) == 0 }

// Any element type, one element at a time.
copy_items :: proc(inout to: []$T, from: []T) -> int {
	n := min(len(to), len(from))
	for i in 0..<n { to[i] = from[i] }
	return n
}

// FNV-1a, for tables. Not for anything an attacker may choose the input of.
hash :: proc(data: []u8) -> u64 {
	h := u64(0xcbf29ce484222325)
	for b in data { h = (h ~ u64(b)) * 0x100000001b3 }
	return h
}
