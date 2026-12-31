// Yann Collet's `xxhash`.
//
// [[ xxhash Fast Hash Algorithm; https://cyan4973.github.io/xxHash/ ]]
package xxhash

/*
	Copyright 2021 Jeroen van Rijn <nom@duclavier.com>.

	Made available under Odin's license, based on the original C code.

	List of contributors:
		Jeroen van Rijn: Initial implementation.
*/

// Copies all of `from` to the start of `to`.
@(private)
mem_copy :: proc(inout to: []u8, from: []u8) {
	assert(len(from) <= len(to))
	for i in 0..<len(from) {
		to[i] = from[i]
	}
}

@(private)
byte_swap_u32 :: proc(x: u32) -> u32 {
	return x<<24 | (x&0xff00)<<8 | (x>>8)&0xff00 | x>>24
}

@(private)
byte_swap_u64 :: proc(x: u64) -> u64 {
	return u64(byte_swap_u32(u32(x)))<<32 | u64(byte_swap_u32(u32(x>>32)))
}

/*
	Version definition
*/
XXH_VERSION_MAJOR   :: 0
XXH_VERSION_MINOR   :: 8
XXH_VERSION_RELEASE :: 1
XXH_VERSION_NUMBER  :: XXH_VERSION_MAJOR*100*100 + XXH_VERSION_MINOR*100 + XXH_VERSION_RELEASE

Error :: enum {
	None = 0,
	Error,
}

XXH_rotl32 :: #force_inline proc(x, r: u32) -> (res: u32) {
	return ((x << r) | (x >> (32 - r)))
}

XXH_rotl64 :: #force_inline proc(x, r: u64) -> (res: u64) {
	return ((x << r) | (x >> (64 - r)))
}

XXH32_read32 :: #force_inline proc(buf: []u8) -> (res: u32) {
	return u32(buf[0]) | u32(buf[1])<<8 | u32(buf[2])<<16 | u32(buf[3])<<24
}

XXH64_read64 :: #force_inline proc(buf: []u8) -> (res: u64) {
	return u64(XXH32_read32(buf)) | u64(XXH32_read32(buf[4:]))<<32
}
