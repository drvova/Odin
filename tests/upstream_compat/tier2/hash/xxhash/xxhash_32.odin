package xxhash

/*
	An implementation of Yann Collet's [xxhash Fast Hash Algorithm](https://cyan4973.github.io/xxHash/).
	Copyright 2021 Jeroen van Rijn <nom@duclavier.com>.

	Made available under Odin's license, based on the original C code.

	List of contributors:
		Jeroen van Rijn: Initial implementation.
*/

/*
	32-bit hash functions
*/
XXH32_hash         :: u32
xxh_u32            :: u32
XXH32_DEFAULT_SEED :: XXH32_hash(0)

XXH32_state :: struct {
	total_len_32: XXH32_hash, /*!< Total length hashed, modulo 2^32 */
	large_len:    XXH32_hash, /*!< Whether the hash is >= 16 (handles @ref total_len_32 overflow) */
	v1:           XXH32_hash, /*!< First accumulator lane */
	v2:           XXH32_hash, /*!< Second accumulator lane */
	v3:           XXH32_hash, /*!< Third accumulator lane */
	v4:           XXH32_hash, /*!< Fourth accumulator lane */
	mem32:        [16]u8, /*!< Internal buffer for partial reads. */
	memsize:      XXH32_hash, /*!< Amount of data in @ref mem32 */
	reserved:     XXH32_hash, /*!< Reserved field. Do not read or write to it, it may be removed. */
}

XXH32_canonical :: struct {
	digest: [4]u8,
}

XXH_PRIME32_1 :: 0x9E3779B1 /*!< 0b10011110001101110111100110110001 */
XXH_PRIME32_2 :: 0x85EBCA77 /*!< 0b10000101111010111100101001110111 */
XXH_PRIME32_3 :: 0xC2B2AE3D /*!< 0b11000010101100101010111000111101 */
XXH_PRIME32_4 :: 0x27D4EB2F /*!< 0b00100111110101001110101100101111 */
XXH_PRIME32_5 :: 0x165667B1 /*!< 0b00010110010101100110011110110001 */

XXH32_round :: #force_inline proc(seed, input: XXH32_hash) -> (res: XXH32_hash) {
	seed := seed

	seed += input * XXH_PRIME32_2
	seed = XXH_rotl32(seed, 13)
	seed *= XXH_PRIME32_1
	return seed
}

/*
	Mix all bits
*/
XXH32_avalanche :: #force_inline proc(h32: u32) -> (res: u32) {
	h32 := h32

	h32 ~= h32 >> 15
	h32 *= XXH_PRIME32_2
	h32 ~= h32 >> 13
	h32 *= XXH_PRIME32_3
	h32 ~= h32 >> 16
	return h32
}

XXH32_finalize :: #force_inline proc(h32: u32, buf: []u8) -> (res: u32) {
	process_1 :: #force_inline proc(h32: u32, buf: []u8) -> (h32_res: u32, buf_res: []u8) {
		b := u32(buf[0])
		h32_res = h32 + b*XXH_PRIME32_5
		h32_res = XXH_rotl32(h32_res, 11) * XXH_PRIME32_1
		return h32_res, buf[1:]
	}

	process_4 :: #force_inline proc(h32: u32, buf: []u8) -> (h32_res: u32, buf_res: []u8) {
		b := XXH32_read32(buf)
		h32_res = h32 + b*XXH_PRIME32_3
		h32_res = XXH_rotl32(h32_res, 17) * XXH_PRIME32_4
		return h32_res, buf[4:]
	}

	buf := buf
	h32 := h32

	n := len(buf) & 15
	for _ in 0..<n/4 {
		h32, buf = process_4(h32, buf)
	}
	for _ in 0..<n%4 {
		h32, buf = process_1(h32, buf)
	}
	return XXH32_avalanche(h32)
}

XXH32_stripes :: #force_inline proc(v: [4]u32, buf: []u8) -> (res: [4]u32, rest: []u8) {
	buf := buf
	res = v
	for len(buf) >= 16 {
		res[0] = XXH32_round(res[0], XXH32_read32(buf)); buf = buf[4:]
		res[1] = XXH32_round(res[1], XXH32_read32(buf)); buf = buf[4:]
		res[2] = XXH32_round(res[2], XXH32_read32(buf)); buf = buf[4:]
		res[3] = XXH32_round(res[3], XXH32_read32(buf)); buf = buf[4:]
	}
	return res, buf
}

XXH32_endian_align :: #force_inline proc(input: []u8, seed := XXH32_DEFAULT_SEED) -> (res: XXH32_hash) {
	buf := input
	length := len(input)

	if length >= 16 {
		v := [4]u32{
			seed+XXH_PRIME32_1+XXH_PRIME32_2,
			seed+XXH_PRIME32_2,
			seed+0,
			seed-XXH_PRIME32_1,
		}
		v, buf = XXH32_stripes(v, buf)

		res = XXH_rotl32(v[0], 1) + XXH_rotl32(v[1], 7) + XXH_rotl32(v[2], 12) + XXH_rotl32(v[3], 18)
	} else {
		res = seed + XXH_PRIME32_5
	}

	res += u32(length)
	return XXH32_finalize(res, buf)
}

XXH32 :: proc(input: []u8, seed := XXH32_DEFAULT_SEED) -> (digest: XXH32_hash) {
	return XXH32_endian_align(input, seed)
}

/*
	******   Hash streaming   ******
*/
XXH32_reset_state :: proc(inout state_ptr: XXH32_state, seed := XXH32_DEFAULT_SEED) -> (err: Error) {
	state := XXH32_state{}

	state.v1 = seed + XXH_PRIME32_1 + XXH_PRIME32_2
	state.v2 = seed + XXH_PRIME32_2
	state.v3 = seed + 0
	state.v4 = seed - XXH_PRIME32_1
	state_ptr = state
	return .None
}

XXH32_update :: proc(inout state: XXH32_state, input: []u8) -> (err: Error) {
	buf := input
	length := len(buf)

	state.total_len_32 += XXH32_hash(length)
	state.large_len |= 1 if length >= 16 || state.total_len_32 >= 16 else 0

	if state.memsize+u32(length) < 16 { /* Fill in tmp buffer */
		mem_copy(inout state.mem32[state.memsize:], input)
		state.memsize += XXH32_hash(length)
		return .None
	}

	if state.memsize > 0 { /* Some data left from previous update */
		mem_copy(inout state.mem32[state.memsize:], input[:16-state.memsize])
		{
			state.v1 = XXH32_round(state.v1, XXH32_read32(state.mem32[0:]))
			state.v2 = XXH32_round(state.v2, XXH32_read32(state.mem32[4:]))
			state.v3 = XXH32_round(state.v3, XXH32_read32(state.mem32[8:]))
			state.v4 = XXH32_round(state.v4, XXH32_read32(state.mem32[12:]))
		}
		buf = buf[16-state.memsize:]
		state.memsize = 0
	}

	if len(buf) >= 16 {
		v := [4]u32{state.v1, state.v2, state.v3, state.v4}
		v, buf = XXH32_stripes(v, buf)

		state.v1 = v[0]
		state.v2 = v[1]
		state.v3 = v[2]
		state.v4 = v[3]
	}

	length = len(buf)
	if length > 0 {
		mem_copy(inout state.mem32[:], buf)
		state.memsize = u32(length)
	}
	return .None
}

XXH32_digest :: proc(state: XXH32_state) -> (res: XXH32_hash) {
	if state.large_len > 0 {
		res = XXH_rotl32(state.v1, 1) + XXH_rotl32(state.v2, 7) + XXH_rotl32(state.v3, 12) + XXH_rotl32(state.v4, 18)
	} else {
		res = state.v3 /* == seed */ + XXH_PRIME32_5
	}

	res += state.total_len_32

	return XXH32_finalize(res, state.mem32[:state.memsize])
}

/*
	******   Canonical representation   ******

	The default return values from XXH functions are unsigned 32 and 64 bit integers.

	The canonical representation uses big endian convention,
	the same convention as human-readable numbers (large digits first).

	This way, hash values can be written into a file or buffer, remaining
	comparable across different systems.

	The following functions allow transformation of hash values to and from their
	canonical format.
*/
XXH32_canonical_from_hash :: proc(hash: XXH32_hash) -> (canonical: XXH32_canonical) {
	for i in 0..<4 {
		canonical.digest[i] = u8(hash >> uint(24-8*i))
	}
	return
}

XXH32_hash_from_canonical :: proc(canonical: XXH32_canonical) -> (hash: XXH32_hash) {
	return byte_swap_u32(XXH32_read32(canonical.digest[:]))
}
