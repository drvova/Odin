package xxhash

/*
	An implementation of Yann Collet's [xxhash Fast Hash Algorithm](https://cyan4973.github.io/xxHash/).
	Copyright 2021 Jeroen van Rijn <nom@duclavier.com>.

	Made available under Odin's license, based on the original C code.

	List of contributors:
		Jeroen van Rijn: Initial implementation.
*/

/*
	===   XXH3 128-bit streaming   ===

	All the functions are actually the same as for 64-bit streaming variant.
	The only difference is the finalization routine.
*/
XXH3_128_reset :: proc(inout state: XXH3_state) -> (err: Error) {
	XXH3_reset_internal(inout state, 0, XXH3_kSecret[:], uint(len(XXH3_kSecret)))
	return .None
}
XXH3_64_reset :: XXH3_128_reset

XXH3_128_reset_with_secret :: proc(inout state: XXH3_state, secret: []u8) -> (err: Error) {
	if len(secret) < XXH3_SECRET_SIZE_MIN {
		return .Error
	}
	XXH3_reset_internal(inout state, 0, secret, uint(len(secret)))
	return .None
}
XXH3_64_reset_with_secret :: XXH3_128_reset_with_secret

XXH3_128_reset_with_seed :: proc(inout state: XXH3_state, seed: XXH64_hash) -> (err: Error) {
	if seed == 0 {
		return XXH3_128_reset(inout state)
	}
	if seed != state.seed {
		XXH3_init_custom_secret(inout state.custom_secret[:], seed)
	}
	XXH3_reset_internal(inout state, seed, NO_SECRET[:0], XXH_SECRET_DEFAULT_SIZE)
	return .None
}
XXH3_64_reset_with_seed :: XXH3_128_reset_with_seed

XXH3_128_update :: proc(inout state: XXH3_state, input: []u8) -> (err: Error) {
	return XXH3_update(inout state, input, XXH3_accumulate_512, XXH3_scramble_accumulator)
}
XXH3_64_update :: XXH3_128_update

XXH3_128_digest :: proc(state: XXH3_state) -> (hash: XXH3_128_hash) {
	secret := state.custom_secret[:] if len(state.external_secret) == 0 else state.external_secret[:]

	if state.total_length > XXH3_MIDSIZE_MAX {
		acc: [XXH_ACC_NB]XXH64_hash
		XXH3_digest_long(inout acc[:], state, secret)

		assert(state.secret_limit+XXH_STRIPE_LEN >= XXH_ACC_NB+XXH_SECRET_MERGEACCS_START)
		{
			h128 := XXH128_hash_t{}

			h128.low = XXH3_mergeAccs(
				acc[:],
				secret[XXH_SECRET_MERGEACCS_START:],
				state.total_length*XXH_PRIME64_1)

			h128.high = XXH3_mergeAccs(
				acc[:],
				secret[state.secret_limit+XXH_STRIPE_LEN-8*XXH_ACC_NB-XXH_SECRET_MERGEACCS_START:],
				~(u64(state.total_length) * XXH_PRIME64_2))

			return h128
		}
	}
	/* len <= XXH3_MIDSIZE_MAX : short code */
	if state.seed != 0 {
		return XXH3_128_with_seed(state.buffer[:state.total_length], state.seed)
	}
	return XXH3_128_with_secret(state.buffer[:state.total_length], secret[:state.secret_limit+XXH_STRIPE_LEN])
}

/*======   Canonical representation   ======*/

XXH3_128_canonical_from_hash :: proc(hash: XXH128_hash_t) -> (canonical: XXH128_canonical) {
	for i in 0..<8 {
		canonical.digest[i] = u8(hash.high >> uint(56-8*i))
		canonical.digest[8+i] = u8(hash.low >> uint(56-8*i))
	}
	return
}

XXH3_128_hash_from_canonical :: proc(src: XXH128_canonical) -> (hash: XXH3_128_hash) {
	hash.high = byte_swap_u64(XXH64_read64(src.digest[0:]))
	hash.low = byte_swap_u64(XXH64_read64(src.digest[8:]))
	return
}

/* ===   XXH3 streaming   === */

// A state is a value here: `state: XXH3_state` makes one, `=` copies it, and there is nothing to destroy.

XXH3_init_state :: proc(inout state: XXH3_state) {
	state.seed = 0
}

// Upstream passes `nil`.
@(private, rodata)
NO_SECRET := [1]u8{0}

XXH3_reset_internal :: proc(inout state: XXH3_state, seed: XXH64_hash, secret: []u8, secret_size: uint) {
	state.buffered_size = 0
	state.reserved32 = 0
	state.stripes_so_far = 0
	state.total_length = 0

	state.acc[0] = XXH_PRIME32_3
	state.acc[1] = XXH_PRIME64_1
	state.acc[2] = XXH_PRIME64_2
	state.acc[3] = XXH_PRIME64_3
	state.acc[4] = XXH_PRIME64_4
	state.acc[5] = XXH_PRIME32_2
	state.acc[6] = XXH_PRIME64_5
	state.acc[7] = XXH_PRIME32_1
	state.seed = seed
	state.external_secret = secret

	assert(secret_size >= XXH3_SECRET_SIZE_MIN)

	state.secret_limit = secret_size - XXH_STRIPE_LEN
	state.stripes_per_block = state.secret_limit / XXH_SECRET_CONSUME_RATE
}

/*
	Note: when XXH3_consumeStripes() is invoked, there must be a guarantee that at least
	one more byte must be consumed from input so that the function can blindly consume
	all stripes using the "normal" secret segment.
*/

XXH3_consume_stripes :: #force_inline proc(
	inout acc: []xxh_u64, inout stripes_so_far: uint, stripes_per_block: uint, input: []u8,
	number_of_stripes: uint, secret: []u8, secret_limit: uint,
	f_acc512: XXH3_accumulate_512_f, f_scramble: XXH3_scramble_accumulator_f) {
	assert(number_of_stripes <= stripes_per_block) /* can handle max 1 scramble per invocation */
	assert(stripes_so_far < stripes_per_block)

	if stripes_per_block-stripes_so_far <= number_of_stripes {
		/* need a scrambling operation */
		stripes_to_end_of_block := stripes_per_block - stripes_so_far
		stripes_after_block := number_of_stripes - stripes_to_end_of_block

		XXH3_accumulate(inout acc, input, secret[stripes_so_far*XXH_SECRET_CONSUME_RATE:], stripes_to_end_of_block, f_acc512)

		f_scramble(inout acc, secret[secret_limit:])
		XXH3_accumulate(inout acc, input[stripes_to_end_of_block*XXH_STRIPE_LEN:], secret, stripes_after_block, f_acc512)
		stripes_so_far = stripes_after_block
	} else {
		XXH3_accumulate(inout acc, input, secret[stripes_so_far*XXH_SECRET_CONSUME_RATE:], number_of_stripes, f_acc512)
		stripes_so_far += number_of_stripes
	}
}

/*
	Both XXH3_64bits_update and XXH3_128bits_update use this routine.
*/
XXH3_update :: #force_inline proc(
	inout state: XXH3_state, input: []u8,
	f_acc512: XXH3_accumulate_512_f,
	f_scramble: XXH3_scramble_accumulator_f) -> (err: Error) {
	input := input
	length := len(input)
	secret := state.custom_secret[:] if len(state.external_secret) == 0 else state.external_secret[:]

	if len(input) == 0 {
		return
	}

	state.total_length += u64(length)
	assert(state.buffered_size <= XXH3_INTERNAL_BUFFER_SIZE)

	if int(state.buffered_size)+length <= XXH3_INTERNAL_BUFFER_SIZE { /* fill in tmp buffer */
		mem_copy(inout state.buffer[state.buffered_size:], input)
		state.buffered_size += u32(length)
		return .None
	}

	/* total input is now > XXH3_INTERNAL_BUFFER_SIZE */
	XXH3_INTERNAL_BUFFER_STRIPES :: XXH3_INTERNAL_BUFFER_SIZE / XXH_STRIPE_LEN

	/*
		Internal buffer is partially filled (always, except at beginning)
		Complete it, then consume it.
	*/
	if state.buffered_size > 0 {
		load_size := int(XXH3_INTERNAL_BUFFER_SIZE - state.buffered_size)

		mem_copy(inout state.buffer[state.buffered_size:], input[:load_size])
		input = input[load_size:]

		XXH3_consume_stripes(
			inout state.acc[:], inout state.stripes_so_far, state.stripes_per_block,
			state.buffer[:], XXH3_INTERNAL_BUFFER_STRIPES,
			secret, state.secret_limit, f_acc512, f_scramble)
		state.buffered_size = 0
	}
	assert(len(input) > 0)

	/* Consume input by a multiple of internal buffer size */
	if len(input) > XXH3_INTERNAL_BUFFER_SIZE {
		consumed := 0
		for len(input)-consumed > XXH3_INTERNAL_BUFFER_SIZE {
			XXH3_consume_stripes(
				inout state.acc[:], inout state.stripes_so_far, state.stripes_per_block,
				input[consumed:], XXH3_INTERNAL_BUFFER_STRIPES,
				secret, state.secret_limit, f_acc512, f_scramble)

			consumed += XXH3_INTERNAL_BUFFER_SIZE
		}
		/*
			For last partial stripe: save the last *consumed* stripe, i.e. the 64 bytes
			immediately preceding the remaining input, so `XXH3_digest_long` can use it
			if fewer than `XXH_STRIPE_LEN` bytes remain buffered.
		*/
		mem_copy(inout state.buffer[XXH3_INTERNAL_BUFFER_SIZE-XXH_STRIPE_LEN:], input[consumed-XXH_STRIPE_LEN:consumed])
		input = input[consumed:]
	}

	length = len(input)
	assert(length > 0)

	/* Some remaining input (always) : buffer it */
	mem_copy(inout state.buffer[:], input)
	state.buffered_size = u32(length)
	return .None
}

XXH3_digest_long :: #force_inline proc(inout acc: []u64, state: XXH3_state, secret: []u8) {
	/*
		Digest on a local copy. This way, the state remains unaltered, and it can
		continue ingesting more input afterwards.
	*/
	for i in 0..<XXH_ACC_NB {
		acc[i] = state.acc[i]
	}

	if state.buffered_size >= XXH_STRIPE_LEN {
		number_of_stripes := uint((state.buffered_size - 1) / XXH_STRIPE_LEN)
		stripes_so_far := state.stripes_so_far

		XXH3_consume_stripes(
			inout acc[:], inout stripes_so_far, state.stripes_per_block, state.buffer[:], number_of_stripes,
			secret, state.secret_limit, XXH3_accumulate_512, XXH3_scramble_accumulator)

		/* last stripe */
		XXH3_accumulate_512(
			inout acc[:],
			state.buffer[state.buffered_size-XXH_STRIPE_LEN:],
			secret[state.secret_limit-XXH_SECRET_LASTACC_START:])
	} else { /* bufferedSize < XXH_STRIPE_LEN */
		last_stripe: [XXH_STRIPE_LEN]u8
		catchup_size := int(XXH_STRIPE_LEN) - int(state.buffered_size)
		assert(state.buffered_size > 0) /* there is always some input buffered */

		mem_copy(inout last_stripe[:], state.buffer[XXH3_INTERNAL_BUFFER_SIZE-catchup_size:])
		mem_copy(inout last_stripe[catchup_size:], state.buffer[:state.buffered_size])
		XXH3_accumulate_512(inout acc[:], last_stripe[:], secret[state.secret_limit-XXH_SECRET_LASTACC_START:])
	}
}

XXH3_64_digest :: proc(state: XXH3_state) -> (hash: XXH64_hash) {
	secret := state.custom_secret[:] if len(state.external_secret) == 0 else state.external_secret[:]

	if state.total_length > XXH3_MIDSIZE_MAX {
		acc: [XXH_ACC_NB]xxh_u64
		XXH3_digest_long(inout acc[:], state, secret[:])

		return XXH3_mergeAccs(acc[:], secret[XXH_SECRET_MERGEACCS_START:], state.total_length*XXH_PRIME64_1)
	}

	/* totalLen <= XXH3_MIDSIZE_MAX: digesting a short input */
	if state.seed != 0 {
		return XXH3_64_with_seed(state.buffer[:state.total_length], state.seed)
	}
	return XXH3_64_with_secret(state.buffer[:state.total_length], secret[:state.secret_limit+XXH_STRIPE_LEN])
}

XXH3_generate_secret :: proc(inout secret_buffer: []u8, custom_seed: []u8) {
	secret_length := len(secret_buffer)
	assert(secret_length >= XXH3_SECRET_SIZE_MIN)

	custom_seed_size := len(custom_seed)
	if custom_seed_size == 0 {
		mem_copy(inout secret_buffer, XXH3_kSecret[:])
		return
	}

	{
		segment_size :: 16
		number_of_segments := u64(XXH_SECRET_DEFAULT_SIZE / segment_size)

		seeds: [12*8]u8
		assert(number_of_segments == 12)
		assert(segment_size*number_of_segments == XXH_SECRET_DEFAULT_SIZE) /* exact multiple */

		scrambler := XXH3_128_canonical_from_hash(XXH3_128_default(custom_seed))

		/*
			Copy customSeed to seeds[], truncating or repeating as necessary.
		*/
		for i in 0..<len(seeds) {
			seeds[i] = custom_seed[i%custom_seed_size]
		}

		/*
			Generate secret
		*/
		mem_copy(inout secret_buffer, scrambler.digest[:])

		for segment_number := u64(1); segment_number < number_of_segments; segment_number += 1 {
			segment_start := segment_number * segment_size

			this_seed := XXH64_read64(seeds[8*segment_number:]) + segment_number
			segment := XXH3_128_canonical_from_hash(XXH3_128_with_seed(scrambler.digest[:], this_seed))

			mem_copy(inout secret_buffer[segment_start:], segment.digest[:])
		}
	}
}
