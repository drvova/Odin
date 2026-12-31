// What the harness of `tier2/hash` calls, by the real `core:hash/xxhash`. The port has no `u128` and no pointers: a hash of
// 128 bits is two halves, and what only reads a state or a canonical hash gets it as a value.
package stock_xxhash

import real "core:hash/xxhash"

XXH_VERSION_NUMBER   :: real.XXH_VERSION_NUMBER
XXH3_SECRET_SIZE_MIN :: real.XXH3_SECRET_SIZE_MIN
Error                :: real.Error

XXH_mul_64_to_128_fold_64 :: real.XXH_mul_64_to_128_fold_64

// One shot

XXH32               :: real.XXH32
XXH64               :: real.XXH64
XXH3_64_default     :: real.XXH3_64_default
XXH3_64_with_seed   :: real.XXH3_64_with_seed
XXH3_64_with_secret :: real.XXH3_64_with_secret

XXH128_hash_t :: struct {
	low:  u64,
	high: u64,
}

XXH3_128_default     :: proc(input: []u8) -> XXH128_hash_t { return halves(real.XXH3_128_default(input)) }
XXH3_128_with_seed   :: proc(input: []u8, seed: u64) -> XXH128_hash_t { return halves(real.XXH3_128_with_seed(input, seed)) }
XXH3_128_with_secret :: proc(input: []u8, secret: []u8) -> XXH128_hash_t { return halves(real.XXH3_128_with_secret(input, secret)) }

XXH3_generate_secret :: real.XXH3_generate_secret

// Streaming

XXH32_state :: real.XXH32_state
XXH64_state :: real.XXH64_state
XXH3_state  :: real.XXH3_state

XXH32_reset_state :: real.XXH32_reset_state
XXH64_reset_state :: real.XXH64_reset_state
XXH32_update      :: real.XXH32_update
XXH64_update      :: real.XXH64_update

XXH32_digest :: proc(state: XXH32_state) -> u32 { state := state; return real.XXH32_digest(&state) }
XXH64_digest :: proc(state: XXH64_state) -> u64 { state := state; return real.XXH64_digest(&state) }

XXH3_64_reset              :: real.XXH3_64_reset
XXH3_64_reset_with_seed    :: real.XXH3_64_reset_with_seed
XXH3_64_reset_with_secret  :: real.XXH3_64_reset_with_secret
XXH3_64_update             :: real.XXH3_64_update
XXH3_128_reset             :: real.XXH3_128_reset
XXH3_128_reset_with_seed   :: real.XXH3_128_reset_with_seed
XXH3_128_reset_with_secret :: real.XXH3_128_reset_with_secret
XXH3_128_update            :: real.XXH3_128_update

XXH3_64_digest  :: proc(state: XXH3_state) -> u64 { state := state; return real.XXH3_64_digest(&state) }
XXH3_128_digest :: proc(state: XXH3_state) -> XXH128_hash_t { state := state; return halves(real.XXH3_128_digest(&state)) }

// Canonical representation

XXH32_canonical  :: real.XXH32_canonical
XXH64_canonical  :: real.XXH64_canonical
XXH128_canonical :: real.XXH128_canonical

XXH32_canonical_from_hash :: real.XXH32_canonical_from_hash
XXH64_canonical_from_hash :: real.XXH64_canonical_from_hash

XXH32_hash_from_canonical :: proc(canonical: XXH32_canonical) -> u32 { c := canonical; return real.XXH32_hash_from_canonical(&c) }
XXH64_hash_from_canonical :: proc(canonical: XXH64_canonical) -> u64 { c := canonical; return real.XXH64_hash_from_canonical(&c) }

XXH3_128_canonical_from_hash :: proc(hash: XXH128_hash_t) -> XXH128_canonical {
	return real.XXH3_128_canonical_from_hash(real.XXH128_hash_t{h = u128(hash.high)<<64 | u128(hash.low)})
}

XXH3_128_hash_from_canonical :: proc(src: XXH128_canonical) -> XXH128_hash_t {
	src := src
	return halves(real.XXH3_128_hash_from_canonical(&src))
}

@(private)
halves :: proc(h: u128) -> XXH128_hash_t { return {low = u64(h), high = u64(h >> 64)} }
