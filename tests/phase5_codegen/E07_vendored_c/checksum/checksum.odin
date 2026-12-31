package checksum

import "std:c"

foreign import lib "checksum.c"
foreign lib {
	digest :: proc(data: [^]u8, len: c.size_t) -> c.uint ---
}

// The safe face of the C library: a slice carries the length C has to be told.
of :: proc(data: []u8) -> u32 {
	result: u32
	unsafe { result = digest(raw_data(data), uint(len(data))) }
	return result
}
