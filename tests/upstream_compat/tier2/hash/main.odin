// Checksums and hashes: what upstream tests, every procedure on every short length at 8 alignments, and streams in many chunks.
package main

import "core:fmt"
import "hash"
import "xxhash"

fail :: proc(name: string, got, want: u64) {
	fmt.printf("FAILED %s: got %016x, want %016x\n", name, got, want)
}

noise :: proc(n: int) -> [dynamic]u8 {
	data: [dynamic]u8
	x := u32(2463534242)
	for _ in 0..<n {
		x ~= x << 13
		x ~= x >> 17
		x ~= x << 5
		append(inout data, u8(x>>11))
	}
	return data
}

bytes_of :: proc(text: string) -> [dynamic]u8 {
	data: [dynamic]u8
	for i in 0..<len(text) {
		append(inout data, text[i])
	}
	return data
}

// Input byte `i` is `u8(i * 31 + 7)`, as in upstream's tests.
pattern :: proc(n: int) -> [dynamic]u8 {
	data: [dynamic]u8
	for i in 0..<n {
		append(inout data, u8((i*31+7)&0xff))
	}
	return data
}

fold :: proc(digest, value: u64) -> u64 {
	x := (digest ~ value) * 0x9e3779b97f4a7c15
	return x ~ (x >> 29)
}

NAMES_LEN :: 29
@(rodata)
NAMES := [NAMES_LEN]string{
	"adler32", "djb2", "djbx33a", "fnv32_no_a", "fnv32a", "fnv64_no_a", "fnv64a", "jenkins", "murmur32", "murmur64a", "murmur64b", "sdbm",
	"ginger8", "ginger16", "crc16_ccitt_0x1021", "crc32", "crc64_ecma_182", "crc64_xz", "crc64_iso_3306", "crc64_iso_3306_inverse",
	"murmur3_x86_32", "murmur3_x86_128", "murmur3_x64_128",
	"XXH32", "XXH64", "XXH3_64_with_seed", "XXH3_128_with_seed", "XXH3_64_with_secret", "XXH3_128_with_secret",
}

// The hash number `which` of `b`. The second half is 0 unless it has 128 bits. Hashes that take no seed ignore it, and
// those with a secret get one whose length the seed chooses.
one :: proc(which: int, b: []u8, seed: u64, secret: []u8) -> [2]u64 {
	s := u32(seed ~ seed>>32)
	h: u64
	switch which {
	case 0: h = u64(hash.adler32(b, s))
	case 1: h = u64(hash.djb2(b, s))
	case 2:
		x := hash.djbx33a(b, s)
		r: [2]u64
		for i in 0..<16 {
			r[i/8] = r[i/8]<<8 | u64(x[i])
		}
		return r
	case 3:  h = u64(hash.fnv32_no_a(b, s))
	case 4:  h = u64(hash.fnv32a(b, s))
	case 5:  h = hash.fnv64_no_a(b, seed)
	case 6:  h = hash.fnv64a(b, seed)
	case 7:  h = u64(hash.jenkins(b, s))
	case 8:  h = u64(hash.murmur32(b, s))
	case 9:  h = hash.murmur64a(b, seed)
	case 10: h = hash.murmur64b(b, seed)
	case 11: h = u64(hash.sdbm(b, s))
	case 12: h = u64(hash.ginger8(b))
	case 13: h = u64(hash.ginger16(b))
	case 14: h = u64(hash.crc16_ccitt_0x1021(b, u16(s)))
	case 15: h = u64(hash.crc32(b, s))
	case 16: h = hash.crc64_ecma_182(b, seed)
	case 17: h = hash.crc64_xz(b, seed)
	case 18: h = hash.crc64_iso_3306(b, seed)
	case 19: h = hash.crc64_iso_3306_inverse(b, seed)
	case 20: h = u64(hash.murmur3_x86_32(b, s))
	case 21:
		x := hash.murmur3_x86_128(b, s)
		return {x.high, x.low}
	case 22:
		x := hash.murmur3_x64_128(b, s)
		return {x.high, x.low}
	case 23: h = u64(xxhash.XXH32(b, s))
	case 24: h = xxhash.XXH64(b, seed)
	case 25: h = xxhash.XXH3_64_with_seed(b, seed)
	case 26:
		x := xxhash.XXH3_128_with_seed(b, seed)
		return {x.high, x.low}
	case 27: h = xxhash.XXH3_64_with_secret(b, secret_of(seed, secret))
	case 28:
		x := xxhash.XXH3_128_with_secret(b, secret_of(seed, secret))
		return {x.high, x.low}
	}
	return {h, 0}
}

secret_of :: proc(seed: u64, secret: []u8) -> []u8 {
	return secret[:xxhash.XXH3_SECRET_SIZE_MIN+int(seed%65)]
}

SEEDS_LEN :: 4
@(rodata)
SEEDS := [SEEDS_LEN]u64{0, 1, 0x9e3779b97f4a7c15, 0xffffffffffffffff}

sweeps :: proc() {
	data := noise(4200)
	secret := noise(1000)

	// Each value, to find a difference by.
	for which in 0..<NAMES_LEN {
		fmt.println(NAMES[which])
		for n in 0..=300 {
			h := one(which, data[n%8:][:n], SEEDS[n%SEEDS_LEN], secret[500:])
			fmt.printf("%016x", h[0])
			if h[1] != 0 {
				fmt.printf("%016x", h[1])
			}
			if n%8 == 7 {
				fmt.println()
			} else {
				fmt.print(" ")
			}
		}
		fmt.println()
	}

	borders := [?]int{
		319, 320, 321, 383, 384, 385, 511, 512, 513, 575, 576, 577, 1023, 1024, 1025, 1087, 1088, 1089, 2047, 2048, 2049, 4095, 4096, 4097,
	}
	for which in 0..<NAMES_LEN {
		for offset in 0..<8 {
			digest: u64
			for n in 0..=300 {
				h := one(which, data[offset:][:n], SEEDS[offset%SEEDS_LEN], secret[offset:])
				digest = fold(fold(digest, h[0]), h[1])
			}
			fmt.print(NAMES[which], offset)
			fmt.printf(" %016x", digest)
			digest = 0
			for n in borders {
				h := one(which, data[offset:][:n], SEEDS[(offset+n)%SEEDS_LEN], secret[offset:])
				digest = fold(fold(digest, h[0]), h[1])
			}
			fmt.printf(" %016x\n", digest)
		}
	}

	fmt.print("ginger_hash8")
	for i in 0..<256 {
		fmt.printf(" %02x", hash.ginger_hash8(u8(i)))
	}
	fmt.println()
	digest: u64
	for i in 0..<65536 {
		digest = fold(digest, u64(hash.ginger_hash16(u16(i))))
		if i%4096 == 4095 {
			fmt.printf("ginger_hash16 %d %016x\n", i, digest)
		}
	}
}

// The product of 128 bits that XXH3 is built on, where carries are most likely to go missing.
products :: proc() {
	edges := [?]u64{0, 1, 2, 0x7fffffff, 0x80000000, 0xffffffff, 0x100000000, 0x100000001, 0x7fffffffffffffff, 0x8000000000000000, 0xffffffff00000000, 0xffffffffffffffff}
	for a in edges {
		for b in edges {
			fmt.printf("%016x ", xxhash.XXH_mul_64_to_128_fold_64(a, b))
		}
		fmt.println()
	}
	x := u64(88172645463325252)
	digest: u64
	for i in 0..<20000 {
		a := x
		x ~= x << 13
		x ~= x >> 7
		x ~= x << 17
		digest = fold(digest, xxhash.XXH_mul_64_to_128_fold_64(a, x))
		if i%2000 == 1999 {
			fmt.printf("products %d %016x\n", i, digest)
		}
	}
}

@(rodata)
VECTOR_KINDS := [5]string{"XXH32", "XXH64", "XXH3_64", "XXH3_128 high", "XXH3_128 low"}

hashes_of :: proc(b: []u8, seed: u64) -> [5]u64 {
	h := xxhash.XXH3_128_with_seed(b, seed)
	return {u64(xxhash.XXH32(b, u32(seed))), xxhash.XXH64(b, seed), xxhash.XXH3_64_with_seed(b, seed), h.high, h.low}
}

words_of :: proc(v: Hashes) -> [5]u64 {
	return {u64(v.xxh_32), v.xxh_64, v.xxh3_64, v.xxh3_128_high, v.xxh3_128_low}
}

xxhash_vectors :: proc() -> int {
	t: Tally
	zeros: [dynamic]u8
	for _ in 0..<ZERO_VECTOR_SIZE {
		append(inout zeros, 0)
	}
	got := hashes_of(zeros[:], 0)
	want := words_of(ZERO_VECTOR)
	for j in 0..<len(got) {
		expect(inout t, VECTOR_KINDS[j], got[j], want[j])
	}
	for i in 0..<3 {
		for n in 0..<257 {
			got = hashes_of(zeros[:n], VECTOR_SEEDS[i])
			want = words_of(SEEDED_VECTORS[i][n])
			for j in 0..<len(got) {
				expect(inout t, VECTOR_KINDS[j], got[j], want[j])
			}
		}
	}
	// Without a seed.
	for n in 0..<257 {
		v := SEEDED_VECTORS[0][n]
		b := zeros[:n]
		expect(inout t, "XXH32", u64(xxhash.XXH32(b)), u64(v.xxh_32))
		expect(inout t, "XXH64", xxhash.XXH64(b), v.xxh_64)
		expect(inout t, "XXH3_64_default", xxhash.XXH3_64_default(b), v.xxh3_64)
		h := xxhash.XXH3_128_default(b)
		expect(inout t, "XXH3_128_default high", h.high, v.xxh3_128_high)
		expect(inout t, "XXH3_128_default low", h.low, v.xxh3_128_low)
	}
	for i in 0..<2 {
		secret := bytes_of(VECTOR_SECRETS[i])
		for n in 0..<257 {
			v := SECRET_VECTORS[i][n]
			expect(inout t, "XXH3_64_with_secret", xxhash.XXH3_64_with_secret(zeros[:n], secret[:]), v.xxh3_64)
			h := xxhash.XXH3_128_with_secret(zeros[:n], secret[:])
			expect(inout t, "XXH3_128_with_secret high", h.high, v.xxh3_128_high)
			expect(inout t, "XXH3_128_with_secret low", h.low, v.xxh3_128_low)
		}
	}

	data := pattern(65553)
	nothing: [1]u8
	chunks := [?]int{1, 64, 256, 1000, 1024, 4096}
	for i in 0..<len(XXH3_PATTERN_VECTORS) {
		v := XXH3_PATTERN_VECTORS[i]
		b := data[:v.length]
		expect(inout t, "XXH3_64, pattern", xxhash.XXH3_64_with_seed(b, v.seed), v.xxh3_64)
		h := xxhash.XXH3_128_with_seed(b, v.seed)
		expect(inout t, "XXH3_128, pattern, high", h.high, v.xxh3_128_high)
		expect(inout t, "XXH3_128, pattern, low", h.low, v.xxh3_128_low)
		for chunk in chunks {
			s := streamed_xxh3(b, chunk, v.seed, nothing[:0])
			expect(inout t, "XXH3_64, streamed pattern", s[0], v.xxh3_64)
			expect(inout t, "XXH3_128, streamed pattern, high", s[1], v.xxh3_128_high)
			expect(inout t, "XXH3_128, streamed pattern, low", s[2], v.xxh3_128_low)
		}
	}
	return report("vectors of xxhash", t)
}

// XXH3 of `data` in chunks of `chunk` bytes, or in chunks that keep growing from nothing if that is 0: 64 bits, and 128 in two
// halves. The two only differ in the digest, so one pass covers both, and a digest on the way must not change the next.
streamed_xxh3 :: proc(data: []u8, chunk: int, seed: u64, secret: []u8) -> [3]u64 {
	state: xxhash.XXH3_state
	if len(secret) > 0 {
		xxhash.XXH3_128_reset_with_secret(inout state, secret)
	} else {
		xxhash.XXH3_128_reset_with_seed(inout state, seed)
	}
	n := chunk
	half := len(data) / 2
	for at := 0; at < len(data); {
		end := min(at+n, len(data))
		xxhash.XXH3_128_update(inout state, data[at:end])
		if at <= half && half < end {
			xxhash.XXH3_64_digest(state)
		}
		at = end
		if chunk == 0 {
			n += 1
		}
	}
	h := xxhash.XXH3_128_digest(state)
	return {xxhash.XXH3_64_digest(state), h.high, h.low}
}

streamed_old :: proc(data: []u8, chunk: int, seed: u64) -> [2]u64 {
	small: xxhash.XXH32_state
	large: xxhash.XXH64_state
	xxhash.XXH32_reset_state(inout small, u32(seed))
	xxhash.XXH64_reset_state(inout large, seed)
	n := chunk
	for at := 0; at < len(data); {
		end := min(at+n, len(data))
		xxhash.XXH32_update(inout small, data[at:end])
		xxhash.XXH64_update(inout large, data[at:end])
		at = end
		if chunk == 0 {
			n += 1
		}
	}
	return {u64(xxhash.XXH32_digest(small)), xxhash.XXH64_digest(large)}
}

streams :: proc() -> int {
	t: Tally
	data := pattern(16*1024 + 64)
	custom: [192]u8
	for i in 0..<len(custom) {
		custom[i] = u8((i*7 + 3) & 0xff)
	}
	chunks := [?]int{0, 1, 3, 7, 15, 16, 17, 31, 32, 33, 63, 64, 65, 100, 191, 192, 193, 255, 256, 257, 300, 511, 512, 513, 1000, 1023, 1024, 1025, 4096}
	lengths: [dynamic]int
	for n in 0..=600 {
		append(inout lengths, n)
	}
	more := [?]int{1023, 1024, 1025, 1087, 1088, 1089, 2047, 2048, 2049, 4095, 4096, 4097, 10000, 10001, 16*1024+63}
	for n in more {
		append(inout lengths, n)
	}

	modes := [?]string{"default", "seeded", "custom secret"}
	for mode in 0..<len(modes) {
		seed := u64(0x9e3779b97f4a7c15) if mode == 1 else 0
		secret := custom[:] if mode == 2 else custom[:0]
		digest: u64
		for k in 0..<len(lengths) {
			// Upstream takes every length up to 1100 with every chunk; here each length has one, and the next mode another.
			n := lengths[k]
			chunk := chunks[(k+7*mode)%len(chunks)]
			b := data[k%8:][:n-k%8 if n >= 8 else 0]
			got := streamed_xxh3(b, chunk, seed, secret)
			short := xxhash.XXH3_64_with_secret(b, secret) if mode == 2 else xxhash.XXH3_64_with_seed(b, seed)
			long := xxhash.XXH3_128_with_secret(b, secret) if mode == 2 else xxhash.XXH3_128_with_seed(b, seed)
			expect(inout t, "XXH3_64, streamed", got[0], short)
			expect(inout t, "XXH3_128, streamed, high", got[1], long.high)
			expect(inout t, "XXH3_128, streamed, low", got[2], long.low)
			old := streamed_old(b, chunk, seed)
			expect(inout t, "XXH32, streamed", old[0], u64(xxhash.XXH32(b, u32(seed))))
			expect(inout t, "XXH64, streamed", old[1], xxhash.XXH64(b, seed))
			digest = fold(fold(fold(fold(fold(digest, got[0]), got[1]), got[2]), old[0]), old[1])
			if k%50 == 49 {
				fmt.printf("streams, %s, %d: %016x\n", modes[mode], n, digest)
			}
		}
	}

	// Every chunk size on one length, and one state for all, so that nothing stays behind in it.
	state: xxhash.XXH3_state
	for chunk in chunks {
		b := data[1:4500]
		xxhash.XXH3_64_reset(inout state)
		for at := 0; at < len(b); at += max(chunk, 2) {
			xxhash.XXH3_64_update(inout state, b[at:min(at+max(chunk, 2), len(b))])
		}
		fmt.printf("reused %d %016x", chunk, xxhash.XXH3_64_digest(state))
		xxhash.XXH3_64_reset_with_seed(inout state, u64(chunk))
		xxhash.XXH3_64_update(inout state, b[:chunk])
		fmt.printf(" %016x", xxhash.XXH3_64_digest(state))
		copied := state
		xxhash.XXH3_64_update(inout state, b[chunk:])
		xxhash.XXH3_64_update(inout copied, b[:77])
		fmt.printf(" %016x %016x", xxhash.XXH3_64_digest(state), xxhash.XXH3_64_digest(copied))
		xxhash.XXH3_64_reset_with_secret(inout state, custom[:136+chunk%50])
		xxhash.XXH3_64_update(inout state, b)
		fmt.printf(" %016x\n", xxhash.XXH3_64_digest(state))
	}
	fmt.println("secret of 135 bytes:", xxhash.XXH3_64_reset_with_secret(inout state, custom[:135]) == .Error)
	fmt.println("secret of 136 bytes:", xxhash.XXH3_64_reset_with_secret(inout state, custom[:136]) == .None)
	return report("streams of xxhash", t)
}

secrets_and_canonical :: proc() -> int {
	t: Tally
	data := noise(300)
	seed_lengths := [?]int{0, 1, 2, 11, 48, 95, 96, 97, 192, 300}
	for n in seed_lengths {
		for extra in 0..<2 {
			buffer: [208]u8
			xxhash.XXH3_generate_secret(inout buffer[:192+16*extra], data[:n])
			fmt.print("secret", n, "")
			for b in buffer {
				fmt.printf("%02x", b)
			}
			fmt.printf(" %016x\n", xxhash.XXH3_64_with_secret(data[:], buffer[:]))
		}
	}
	for n in 0..<20 {
		b := data[:n]
		h32 := xxhash.XXH32(b)
		h64 := xxhash.XXH64(b)
		h128 := xxhash.XXH3_128_default(b)
		c32 := xxhash.XXH32_canonical_from_hash(h32)
		c64 := xxhash.XXH64_canonical_from_hash(h64)
		c128 := xxhash.XXH3_128_canonical_from_hash(h128)
		fmt.print("canonical ")
		for x in c32.digest {
			fmt.printf("%02x", x)
		}
		fmt.print(" ")
		for x in c64.digest {
			fmt.printf("%02x", x)
		}
		fmt.print(" ")
		for x in c128.digest {
			fmt.printf("%02x", x)
		}
		fmt.println()
		back := xxhash.XXH3_128_hash_from_canonical(c128)
		expect(inout t, "XXH32_hash_from_canonical", u64(xxhash.XXH32_hash_from_canonical(c32)), u64(h32))
		expect(inout t, "XXH64_hash_from_canonical", xxhash.XXH64_hash_from_canonical(c64), h64)
		expect(inout t, "XXH3_128_hash_from_canonical, high", back.high, h128.high)
		expect(inout t, "XXH3_128_hash_from_canonical, low", back.low, h128.low)
	}
	fmt.println("version", xxhash.XXH_VERSION_NUMBER)
	return report("canonical hashes", t)
}

Random :: struct {
	x: u64,
}

next :: proc(inout random: Random) -> u64 {
	random.x ~= random.x << 13
	random.x ~= random.x >> 7
	random.x ~= random.x << 17
	return random.x
}

// Any length, start, seed and secret together, and any cuts, with digests on the way. The states are reset, never made anew.
random_inputs :: proc() -> int {
	t: Tally
	data := noise(6000)
	random := Random{0x1234567deadbeef1}
	xxh3: xxhash.XXH3_state
	xxh32: xxhash.XXH32_state
	xxh64: xxhash.XXH64_state
	for i in 0..<240 {
		n := int(next(inout random) % (3000 if i%8 == 0 else 400))
		b := data[int(next(inout random)%3000):][:n]
		seed := next(inout random)
		secret := data[int(next(inout random)%5000):][:736]
		digest: u64
		for which in 0..<NAMES_LEN {
			h := one(which, b, seed, secret)
			digest = fold(fold(digest, h[0]), h[1])
		}
		fmt.printf("random %d %d %016x", i, n, digest)

		secret = secret[:xxhash.XXH3_SECRET_SIZE_MIN+int(next(inout random)%600)]
		want := xxhash.XXH3_128_with_seed(b, seed)
		if i%3 == 0 {
			xxhash.XXH3_128_reset_with_secret(inout xxh3, secret)
			want = xxhash.XXH3_128_with_secret(b, secret)
		} else if i%3 == 1 {
			xxhash.XXH3_128_reset(inout xxh3)
			want = xxhash.XXH3_128_default(b)
		} else {
			xxhash.XXH3_128_reset_with_seed(inout xxh3, seed)
		}
		xxhash.XXH32_reset_state(inout xxh32, u32(seed))
		xxhash.XXH64_reset_state(inout xxh64, seed)
		digest = 0
		limit := 2 + next(inout random)%600
		for at := 0; at < n; {
			end := min(at+int(next(inout random)%limit), n)
			xxhash.XXH3_128_update(inout xxh3, b[at:end])
			xxhash.XXH32_update(inout xxh32, b[at:end])
			xxhash.XXH64_update(inout xxh64, b[at:end])
			if random.x>>62 == 0 {
				digest = fold(digest, xxhash.XXH3_64_digest(xxh3))
				digest = fold(fold(digest, u64(xxhash.XXH32_digest(xxh32))), xxhash.XXH64_digest(xxh64))
			}
			at = end
		}
		got := xxhash.XXH3_128_digest(xxh3)
		expect(inout t, "XXH3_128, random cuts, high", got.high, want.high)
		expect(inout t, "XXH3_128, random cuts, low", got.low, want.low)
		expect(inout t, "XXH32, random cuts", u64(xxhash.XXH32_digest(xxh32)), u64(xxhash.XXH32(b, u32(seed))))
		expect(inout t, "XXH64, random cuts", xxhash.XXH64_digest(xxh64), xxhash.XXH64(b, seed))
		digest = fold(fold(digest, xxhash.XXH3_64_digest(xxh3)), u64(hash.crc32_combine(u32(seed), u32(seed>>32), int(seed>>20))))
		fmt.printf(" %016x\n", digest)
	}
	return report("random cuts of xxhash", t)
}

// The seeds that a caller leaves out.
default_seeds :: proc() {
	data := noise(100)
	for n in 0..=100 {
		b := data[:n]
		digest := u64(hash.adler32(b))
		digest = fold(digest, u64(hash.djb2(b)))
		x := hash.djbx33a(b)
		for v in x {
			digest = fold(digest, u64(v))
		}
		digest = fold(digest, u64(hash.fnv32_no_a(b)))
		digest = fold(digest, u64(hash.fnv32a(b)))
		digest = fold(digest, hash.fnv64_no_a(b))
		digest = fold(digest, hash.fnv64a(b))
		digest = fold(digest, u64(hash.jenkins(b)))
		digest = fold(digest, u64(hash.murmur32(b)))
		digest = fold(digest, hash.murmur64a(b))
		digest = fold(digest, hash.murmur64b(b))
		digest = fold(digest, u64(hash.sdbm(b)))
		digest = fold(digest, u64(hash.crc16_ccitt_0x1021(b)))
		digest = fold(digest, u64(hash.crc32(b)))
		digest = fold(digest, hash.crc64_ecma_182(b))
		digest = fold(digest, hash.crc64_xz(b))
		digest = fold(digest, hash.crc64_iso_3306(b))
		digest = fold(digest, hash.crc64_iso_3306_inverse(b))
		digest = fold(digest, u64(hash.murmur3_x86_32(b)))
		x86 := hash.murmur3_x86_128(b)
		digest = fold(fold(digest, x86.high), x86.low)
		x64 := hash.murmur3_x64_128(b)
		digest = fold(fold(digest, x64.high), x64.low)
		fmt.printf("default seeds %d %016x\n", n, digest)
	}
}

report :: proc(name: string, t: Tally) -> int {
	fmt.printf("%s: %d checked, %d failed\n", name, t.checked, t.failed)
	return t.failed
}

main :: proc() {
	failed := hash_vectors()
	failed += hash_references()
	failed += xxhash_vectors()
	failed += streams()
	failed += secrets_and_canonical()
	failed += random_inputs()
	fmt.println("vectors that failed:", failed)
	default_seeds()
	products()
	sweeps()
}
