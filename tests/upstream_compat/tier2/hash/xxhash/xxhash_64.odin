package xxhash

/*
	An implementation of Yann Collet's [xxhash Fast Hash Algorithm](https://cyan4973.github.io/xxHash/).
	Copyright 2021 Jeroen van Rijn <nom@duclavier.com>.

	Made available under Odin's license, based on the original C code.

	List of contributors:
		Jeroen van Rijn: Initial implementation.
*/

/*
	64-bit hash functions
*/
XXH64_hash         :: u64
xxh_u64            :: u64
XXH64_DEFAULT_SEED :: XXH64_hash(0)

XXH64_state :: struct {
	total_len:  XXH64_hash, /*!< Total length hashed. This is always 64-bit. */
	v1:         XXH64_hash, /*!< First accumulator lane */
	v2:         XXH64_hash, /*!< Second accumulator lane */
	v3:         XXH64_hash, /*!< Third accumulator lane */
	v4:         XXH64_hash, /*!< Fourth accumulator lane */
	mem64:      [32]u8, /*!< Internal buffer for partial reads. */
	memsize:    XXH32_hash, /*!< Amount of data in @ref mem64 */
	reserved32: XXH32_hash, /*!< Reserved field, needed for padding anyways*/
	reserved64: XXH64_hash, /*!< Reserved field. Do not read or write to it, it may be removed. */
}

XXH64_canonical :: struct {
	digest: [8]u8,
}

XXH_PRIME64_1 :: 0x9E3779B185EBCA87 /*!< 0b1001111000110111011110011011000110000101111010111100101010000111 */
XXH_PRIME64_2 :: 0xC2B2AE3D27D4EB4F /*!< 0b1100001010110010101011100011110100100111110101001110101101001111 */
XXH_PRIME64_3 :: 0x165667B19E3779F9 /*!< 0b0001011001010110011001111011000110011110001101110111100111111001 */
XXH_PRIME64_4 :: 0x85EBCA77C2B2AE63 /*!< 0b1000010111101011110010100111011111000010101100101010111001100011 */
XXH_PRIME64_5 :: 0x27D4EB2F165667C5 /*!< 0b0010011111010100111010110010111100010110010101100110011111000101 */

XXH64_round :: proc(acc, input: xxh_u64) -> (res: xxh_u64) {
	acc := acc

	acc += input * XXH_PRIME64_2
	acc = XXH_rotl64(acc, 31)
	acc *= XXH_PRIME64_1
	return acc
}

XXH64_mergeRound :: proc(acc, val: xxh_u64) -> (res: xxh_u64) {
	res = acc ~ XXH64_round(0, val)
	res = res*XXH_PRIME64_1 + XXH_PRIME64_4
	return res
}

XXH64_avalanche :: proc(h64: xxh_u64) -> (res: xxh_u64) {
	res = h64
	res ~= res >> 33
	res *= XXH_PRIME64_2
	res ~= res >> 29
	res *= XXH_PRIME64_3
	res ~= res >> 32
	return res
}

XXH64_finalize :: proc(h64: xxh_u64, buf: []u8) -> (res: xxh_u64) {
	buf := buf
	length := len(buf) & 31
	res = h64

	for length >= 8 {
		b := XXH64_read64(buf)
		k1 := XXH64_round(0, b)
		buf = buf[8:]
		res ~= k1
		res = XXH_rotl64(res, 27)*XXH_PRIME64_1 + XXH_PRIME64_4
		length -= 8
	}

	if length >= 4 {
		res ~= xxh_u64(XXH32_read32(buf)) * XXH_PRIME64_1
		buf = buf[4:]
		res = XXH_rotl64(res, 23)*XXH_PRIME64_2 + XXH_PRIME64_3
		length -= 4
	}

	for length > 0 {
		b := xxh_u64(buf[0])
		buf = buf[1:]
		res ~= b * XXH_PRIME64_5
		res = XXH_rotl64(res, 11) * XXH_PRIME64_1
		length -= 1
	}
	return XXH64_avalanche(res)
}

XXH64_endian_align :: proc(input: []u8, seed := XXH64_DEFAULT_SEED) -> (res: xxh_u64) {
	buf := input
	length := len(buf)

	if length >= 32 {
		v1 := seed + XXH_PRIME64_1 + XXH_PRIME64_2
		v2 := seed + XXH_PRIME64_2
		v3 := seed + 0
		v4 := seed - XXH_PRIME64_1

		for len(buf) >= 32 {
			v1 = XXH64_round(v1, XXH64_read64(buf)); buf = buf[8:]
			v2 = XXH64_round(v2, XXH64_read64(buf)); buf = buf[8:]
			v3 = XXH64_round(v3, XXH64_read64(buf)); buf = buf[8:]
			v4 = XXH64_round(v4, XXH64_read64(buf)); buf = buf[8:]
		}

		res = XXH_rotl64(v1, 1) + XXH_rotl64(v2, 7) + XXH_rotl64(v3, 12) + XXH_rotl64(v4, 18)
		res = XXH64_mergeRound(res, v1)
		res = XXH64_mergeRound(res, v2)
		res = XXH64_mergeRound(res, v3)
		res = XXH64_mergeRound(res, v4)
	} else {
		res = seed + XXH_PRIME64_5
	}
	res += xxh_u64(length)

	return XXH64_finalize(res, buf)
}

XXH64 :: proc(input: []u8, seed := XXH64_DEFAULT_SEED) -> (digest: XXH64_hash) {
	return XXH64_endian_align(input, seed)
}

/*
	******   Hash Streaming   ******
*/
XXH64_reset_state :: proc(inout state_ptr: XXH64_state, seed := XXH64_DEFAULT_SEED) -> (err: Error) {
	state := XXH64_state{}

	state.v1 = seed + XXH_PRIME64_1 + XXH_PRIME64_2
	state.v2 = seed + XXH_PRIME64_2
	state.v3 = seed + 0
	state.v4 = seed - XXH_PRIME64_1
	state_ptr = state
	return .None
}

XXH64_update :: proc(inout state: XXH64_state, input: []u8) -> (err: Error) {
	buf := input
	length := len(buf)

	state.total_len += u64(length)

	if state.memsize+u32(length) < 32 { /* fill in tmp buffer */
		mem_copy(inout state.mem64[state.memsize:], input)
		state.memsize += u32(length)
		return .None
	}

	if state.memsize > 0 { /* tmp buffer is full */
		mem_copy(inout state.mem64[state.memsize:], input[:32-state.memsize])
		{
			state.v1 = XXH64_round(state.v1, XXH64_read64(state.mem64[0:]))
			state.v2 = XXH64_round(state.v2, XXH64_read64(state.mem64[8:]))
			state.v3 = XXH64_round(state.v3, XXH64_read64(state.mem64[16:]))
			state.v4 = XXH64_round(state.v4, XXH64_read64(state.mem64[24:]))
		}
		buf = buf[32-state.memsize:]
		state.memsize = 0
	}

	if len(buf) >= 32 {
		v1 := state.v1
		v2 := state.v2
		v3 := state.v3
		v4 := state.v4

		for len(buf) >= 32 {
			v1 = XXH64_round(v1, XXH64_read64(buf)); buf = buf[8:]
			v2 = XXH64_round(v2, XXH64_read64(buf)); buf = buf[8:]
			v3 = XXH64_round(v3, XXH64_read64(buf)); buf = buf[8:]
			v4 = XXH64_round(v4, XXH64_read64(buf)); buf = buf[8:]
		}

		state.v1 = v1
		state.v2 = v2
		state.v3 = v3
		state.v4 = v4
	}

	length = len(buf)
	if length > 0 {
		mem_copy(inout state.mem64[:], buf)
		state.memsize = u32(length)
	}
	return .None
}

XXH64_digest :: proc(state: XXH64_state) -> (res: XXH64_hash) {
	if state.total_len >= 32 {
		v1 := state.v1
		v2 := state.v2
		v3 := state.v3
		v4 := state.v4

		res = XXH_rotl64(v1, 1) + XXH_rotl64(v2, 7) + XXH_rotl64(v3, 12) + XXH_rotl64(v4, 18)
		res = XXH64_mergeRound(res, v1)
		res = XXH64_mergeRound(res, v2)
		res = XXH64_mergeRound(res, v3)
		res = XXH64_mergeRound(res, v4)
	} else {
		res = state.v3 /*seed*/ + XXH_PRIME64_5
	}
	res += XXH64_hash(state.total_len)

	return XXH64_finalize(res, state.mem64[:state.memsize])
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
XXH64_canonical_from_hash :: proc(hash: XXH64_hash) -> (canonical: XXH64_canonical) {
	for i in 0..<8 {
		canonical.digest[i] = u8(hash >> uint(56-8*i))
	}
	return
}

XXH64_hash_from_canonical :: proc(canonical: XXH64_canonical) -> (hash: XXH64_hash) {
	return byte_swap_u64(XXH64_read64(canonical.digest[:]))
}
