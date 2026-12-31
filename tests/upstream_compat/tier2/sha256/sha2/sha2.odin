/*
`SHA2` hash algorithm family.

See:
- [[ https://nvlpubs.nist.gov/nistpubs/FIPS/NIST.FIPS.180-4.pdf ]]
- [[ https://datatracker.ietf.org/doc/html/rfc3874 ]]
*/
package sha2

/*
    Copyright 2021 zhibog
    Made available under Odin's license.

    List of contributors:
        zhibog, dotbmp:  Initial implementation.
*/

// DIGEST_SIZE_224 is the SHA-224 digest size in bytes.
DIGEST_SIZE_224 :: 28
// DIGEST_SIZE_256 is the SHA-256 digest size in bytes.
DIGEST_SIZE_256 :: 32
// DIGEST_SIZE_384 is the SHA-384 digest size in bytes.
DIGEST_SIZE_384 :: 48
// DIGEST_SIZE_512 is the SHA-512 digest size in bytes.
DIGEST_SIZE_512 :: 64
// DIGEST_SIZE_512_256 is the SHA-512/256 digest size in bytes.
DIGEST_SIZE_512_256 :: 32

// BLOCK_SIZE_256 is the SHA-224 and SHA-256 block size in bytes.
BLOCK_SIZE_256 :: 64
// BLOCK_SIZE_512 is the SHA-384, SHA-512, and SHA-512/256 block size
// in bytes.
BLOCK_SIZE_512 :: 128

// Context_256 is a SHA-224 or SHA-256 instance.
Context_256 :: struct {
	block:     [BLOCK_SIZE_256]u8,
	h:         [8]u32,
	bitlength: u64,
	length:    u64,
	md_bits:   int,

	is_initialized: bool,
}

// Context_512 is a SHA-384, SHA-512 or SHA-512/256 instance.
Context_512 :: struct {
	block:     [BLOCK_SIZE_512]u8,
	h:         [8]u64,
	bitlength: u64,
	length:    u64,
	md_bits:   int,

	is_initialized: bool,
}

// init_224 initializes a Context_256 for SHA-224.
init_224 :: proc(inout ctx: Context_256) {
	ctx.md_bits = 224
	_init_256(inout ctx)
}

// init_256 initializes a Context_256 for SHA-256.
init_256 :: proc(inout ctx: Context_256) {
	ctx.md_bits = 256
	_init_256(inout ctx)
}

// init_384 initializes a Context_512 for SHA-384.
init_384 :: proc(inout ctx: Context_512) {
	ctx.md_bits = 384
	_init_512(inout ctx)
}

// init_512 initializes a Context_512 for SHA-512.
init_512 :: proc(inout ctx: Context_512) {
	ctx.md_bits = 512
	_init_512(inout ctx)
}

// init_512_256 initializes a Context_512 for SHA-512/256.
init_512_256 :: proc(inout ctx: Context_512) {
	ctx.md_bits = 256
	_init_512(inout ctx)
}

@(private)
_init_256 :: proc(inout ctx: Context_256) {
	switch ctx.md_bits {
	case 224:
		ctx.h[0] = 0xc1059ed8
		ctx.h[1] = 0x367cd507
		ctx.h[2] = 0x3070dd17
		ctx.h[3] = 0xf70e5939
		ctx.h[4] = 0xffc00b31
		ctx.h[5] = 0x68581511
		ctx.h[6] = 0x64f98fa7
		ctx.h[7] = 0xbefa4fa4
	case 256:
		ctx.h[0] = 0x6a09e667
		ctx.h[1] = 0xbb67ae85
		ctx.h[2] = 0x3c6ef372
		ctx.h[3] = 0xa54ff53a
		ctx.h[4] = 0x510e527f
		ctx.h[5] = 0x9b05688c
		ctx.h[6] = 0x1f83d9ab
		ctx.h[7] = 0x5be0cd19
	case:
		panic("crypto/sha2: invalid digest output length")
	}

	ctx.length = 0
	ctx.bitlength = 0

	ctx.is_initialized = true
}

@(private)
_init_512 :: proc(inout ctx: Context_512) {
	switch ctx.md_bits {
	case 256:
		// SHA-512/256
		ctx.h[0] = 0x22312194fc2bf72c
		ctx.h[1] = 0x9f555fa3c84c64c2
		ctx.h[2] = 0x2393b86b6f53b151
		ctx.h[3] = 0x963877195940eabd
		ctx.h[4] = 0x96283ee2a88effe3
		ctx.h[5] = 0xbe5e1e2553863992
		ctx.h[6] = 0x2b0199fc2c85b8aa
		ctx.h[7] = 0x0eb72ddc81c52ca2
	case 384:
		// SHA-384
		ctx.h[0] = 0xcbbb9d5dc1059ed8
		ctx.h[1] = 0x629a292a367cd507
		ctx.h[2] = 0x9159015a3070dd17
		ctx.h[3] = 0x152fecd8f70e5939
		ctx.h[4] = 0x67332667ffc00b31
		ctx.h[5] = 0x8eb44a8768581511
		ctx.h[6] = 0xdb0c2e0d64f98fa7
		ctx.h[7] = 0x47b5481dbefa4fa4
	case 512:
		// SHA-512
		ctx.h[0] = 0x6a09e667f3bcc908
		ctx.h[1] = 0xbb67ae8584caa73b
		ctx.h[2] = 0x3c6ef372fe94f82b
		ctx.h[3] = 0xa54ff53a5f1d36f1
		ctx.h[4] = 0x510e527fade682d1
		ctx.h[5] = 0x9b05688c2b3e6c1f
		ctx.h[6] = 0x1f83d9abfb41bd6b
		ctx.h[7] = 0x5be0cd19137e2179
	case:
		panic("crypto/sha2: invalid digest output length")
	}

	ctx.length = 0
	ctx.bitlength = 0

	ctx.is_initialized = true
}

// Copies as much of data as the block has room for after its first bitlength bytes.
@(private="file")
buffer_256 :: proc(inout ctx: Context_256, data: []u8) -> int {
	start := int(ctx.bitlength)
	n := min(len(data), BLOCK_SIZE_256-start)
	for i in 0..<n {
		ctx.block[start+i] = data[i]
	}
	return n
}

// update_256 adds more data to the Context.
update_256 :: proc(inout ctx: Context_256, data: []u8) {
	assert(ctx.is_initialized)

	CURR_BLOCK_SIZE :: BLOCK_SIZE_256

	data := data
	ctx.length += u64(len(data))

	if ctx.bitlength > 0 {
		n := buffer_256(inout ctx, data)
		ctx.bitlength += u64(n)
		if ctx.bitlength == CURR_BLOCK_SIZE {
			block := ctx.block
			sha2_transf_256(inout ctx, block[:])
			ctx.bitlength = 0
		}
		data = data[n:]
	}
	if len(data) >= CURR_BLOCK_SIZE {
		n := len(data) &~ (CURR_BLOCK_SIZE - 1)
		sha2_transf_256(inout ctx, data[:n])
		data = data[n:]
	}
	if len(data) > 0 {
		ctx.bitlength = u64(buffer_256(inout ctx, data))
	}
}

// Copies as much of data as the block has room for after its first bitlength bytes.
@(private="file")
buffer_512 :: proc(inout ctx: Context_512, data: []u8) -> int {
	start := int(ctx.bitlength)
	n := min(len(data), BLOCK_SIZE_512-start)
	for i in 0..<n {
		ctx.block[start+i] = data[i]
	}
	return n
}

// update_512 adds more data to the Context.
update_512 :: proc(inout ctx: Context_512, data: []u8) {
	assert(ctx.is_initialized)

	CURR_BLOCK_SIZE :: BLOCK_SIZE_512

	data := data
	ctx.length += u64(len(data))

	if ctx.bitlength > 0 {
		n := buffer_512(inout ctx, data)
		ctx.bitlength += u64(n)
		if ctx.bitlength == CURR_BLOCK_SIZE {
			block := ctx.block
			sha2_transf_512(inout ctx, block[:])
			ctx.bitlength = 0
		}
		data = data[n:]
	}
	if len(data) >= CURR_BLOCK_SIZE {
		n := len(data) &~ (CURR_BLOCK_SIZE - 1)
		sha2_transf_512(inout ctx, data[:n])
		data = data[n:]
	}
	if len(data) > 0 {
		ctx.bitlength = u64(buffer_512(inout ctx, data))
	}
}

// final_256 finalizes the Context, writes the digest to hash, and calls
// reset_256 on the Context.
//
// If and only if (⟺) finalize_clone is set, final will work on a copy of the Context,
// which is useful for for calculating rolling digests.
final_256 :: proc(inout ctx: Context_256, inout hash: []u8, finalize_clone: bool = false) {
	assert(ctx.is_initialized)
	assert(len(hash)*8 >= ctx.md_bits, "crypto/sha2: invalid destination digest size")

	if finalize_clone {
		tmp_ctx := ctx
		final_256(inout tmp_ctx, inout hash)
		return
	}

	length := ctx.length

	pad: [BLOCK_SIZE_512]u8
	CURR_BLOCK_SIZE :: BLOCK_SIZE_256
	pm_len := 8 // 64-bits for length
	pad_len := u64(CURR_BLOCK_SIZE - pm_len)

	pad[0] = 0x80
	if length%CURR_BLOCK_SIZE < pad_len {
		update_256(inout ctx, pad[0:pad_len-length%CURR_BLOCK_SIZE])
	} else {
		update_256(inout ctx, pad[0:CURR_BLOCK_SIZE+pad_len-length%CURR_BLOCK_SIZE])
	}

	length_lo := length << 3 // Length in bits
	put_u64be(inout pad[:], 0, length_lo)
	update_256(inout ctx, pad[:8])
	assert(ctx.bitlength == 0) // Check for bugs

	for i := 0; i < ctx.md_bits/32; i += 1 {
		put_u32be(inout hash, i*4, ctx.h[i])
	}
	reset_256(inout ctx)
}

// final_512 finalizes the Context, writes the digest to hash, and calls
// reset_512 on the Context.
//
// If and only if (⟺) finalize_clone is set, final will work on a copy of the Context,
// which is useful for for calculating rolling digests.
final_512 :: proc(inout ctx: Context_512, inout hash: []u8, finalize_clone: bool = false) {
	assert(ctx.is_initialized)
	assert(len(hash)*8 >= ctx.md_bits, "crypto/sha2: invalid destination digest size")

	if finalize_clone {
		tmp_ctx := ctx
		final_512(inout tmp_ctx, inout hash)
		return
	}

	length := ctx.length

	pad: [BLOCK_SIZE_512]u8
	CURR_BLOCK_SIZE :: BLOCK_SIZE_512
	pm_len := 16 // 128-bits for length
	pad_len := u64(CURR_BLOCK_SIZE - pm_len)

	pad[0] = 0x80
	if length%CURR_BLOCK_SIZE < pad_len {
		update_512(inout ctx, pad[0:pad_len-length%CURR_BLOCK_SIZE])
	} else {
		update_512(inout ctx, pad[0:CURR_BLOCK_SIZE+pad_len-length%CURR_BLOCK_SIZE])
	}

	length_hi, length_lo := length>>61, length<<3 // Length in bits
	put_u64be(inout pad[:], 0, length_hi)
	put_u64be(inout pad[:], 8, length_lo)
	update_512(inout ctx, pad[0:16])
	assert(ctx.bitlength == 0) // Check for bugs

	for i := 0; i < ctx.md_bits/64; i += 1 {
		put_u64be(inout hash, i*8, ctx.h[i])
	}
	reset_512(inout ctx)
}

// clone_256 clones the Context other into ctx.
clone_256 :: proc(inout ctx: Context_256, other: Context_256) {
	ctx = other
}

// clone_512 clones the Context other into ctx.
clone_512 :: proc(inout ctx: Context_512, other: Context_512) {
	ctx = other
}

// reset_256 sanitizes the Context.  The Context must be re-initialized to
// be used again.
reset_256 :: proc(inout ctx: Context_256) {
	ctx = Context_256{}
}

// reset_512 sanitizes the Context.  The Context must be re-initialized to
// be used again.
reset_512 :: proc(inout ctx: Context_512) {
	ctx = Context_512{}
}

/*
    SHA2 implementation
*/

@(private="file")
rotate_left32 :: proc(x: u32, k: uint) -> u32 {
	return x<<k | x>>(32-k)
}

@(private="file")
rotate_left64 :: proc(x: u64, k: uint) -> u64 {
	return x<<k | x>>(64-k)
}

@(private="file")
get_u32be :: proc(b: []u8) -> u32 {
	return u32(b[0])<<24 | u32(b[1])<<16 | u32(b[2])<<8 | u32(b[3])
}

@(private="file")
get_u64be :: proc(b: []u8) -> u64 {
	return u64(get_u32be(b))<<32 | u64(get_u32be(b[4:]))
}

@(private="file")
put_u32be :: proc(inout b: []u8, at: int, v: u32) {
	for i in 0..<4 {
		b[at+i] = u8(v >> uint(24-8*i))
	}
}

@(private="file")
put_u64be :: proc(inout b: []u8, at: int, v: u64) {
	put_u32be(inout b, at, u32(v>>32))
	put_u32be(inout b, at+4, u32(v))
}

@(private="file")
@(rodata)
SHA256_K := [64]u32{
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
	0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
	0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
	0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
	0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
	0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
	0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
	0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
	0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

@(private="file")
@(rodata)
SHA512_K := [80]u64{
	0x428a2f98d728ae22, 0x7137449123ef65cd,
	0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
	0x3956c25bf348b538, 0x59f111f1b605d019,
	0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
	0xd807aa98a3030242, 0x12835b0145706fbe,
	0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
	0x72be5d74f27b896f, 0x80deb1fe3b1696b1,
	0x9bdc06a725c71235, 0xc19bf174cf692694,
	0xe49b69c19ef14ad2, 0xefbe4786384f25e3,
	0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
	0x2de92c6f592b0275, 0x4a7484aa6ea6e483,
	0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
	0x983e5152ee66dfab, 0xa831c66d2db43210,
	0xb00327c898fb213f, 0xbf597fc7beef0ee4,
	0xc6e00bf33da88fc2, 0xd5a79147930aa725,
	0x06ca6351e003826f, 0x142929670a0e6e70,
	0x27b70a8546d22ffc, 0x2e1b21385c26c926,
	0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
	0x650a73548baf63de, 0x766a0abb3c77b2a8,
	0x81c2c92e47edaee6, 0x92722c851482353b,
	0xa2bfe8a14cf10364, 0xa81a664bbc423001,
	0xc24b8b70d0f89791, 0xc76c51a30654be30,
	0xd192e819d6ef5218, 0xd69906245565a910,
	0xf40e35855771202a, 0x106aa07032bbd1b8,
	0x19a4c116b8d2d0c8, 0x1e376c085141ab53,
	0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
	0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb,
	0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
	0x748f82ee5defb2fc, 0x78a5636f43172f60,
	0x84c87814a1f0ab72, 0x8cc702081a6439ec,
	0x90befffa23631e28, 0xa4506cebde82bde9,
	0xbef9a3f7b2c67915, 0xc67178f2e372532b,
	0xca273eceea26619c, 0xd186b8c721c0c207,
	0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
	0x06f067aa72176fba, 0x0a637dc5a2c898a6,
	0x113f9804bef90dae, 0x1b710b35131c471b,
	0x28db77f523047d84, 0x32caab7b40c72493,
	0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
	0x4cc5d4becb3e42b6, 0x597f299cfc657e2a,
	0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
}

@(private)
SHA256_ROUNDS :: 64
@(private)
SHA512_ROUNDS :: 80

@(private="file")
SHA256_CH :: proc(x, y, z: u32) -> u32 {
	return (x & y) ~ (~x & z)
}

@(private="file")
SHA256_MAJ :: proc(x, y, z: u32) -> u32 {
	return (x & y) ~ (x & z) ~ (y & z)
}

@(private="file")
SHA512_CH :: proc(x, y, z: u64) -> u64 {
	return (x & y) ~ (~x & z)
}

@(private="file")
SHA512_MAJ :: proc(x, y, z: u64) -> u64 {
	return (x & y) ~ (x & z) ~ (y & z)
}

@(private="file")
SHA256_F1 :: proc(x: u32) -> u32 {
	return rotate_left32(x, 30) ~ rotate_left32(x, 19) ~ rotate_left32(x, 10)
}

@(private="file")
SHA256_F2 :: proc(x: u32) -> u32 {
	return rotate_left32(x, 26) ~ rotate_left32(x, 21) ~ rotate_left32(x, 7)
}

@(private="file")
SHA256_F3 :: proc(x: u32) -> u32 {
	return rotate_left32(x, 25) ~ rotate_left32(x, 14) ~ (x >> 3)
}

@(private="file")
SHA256_F4 :: proc(x: u32) -> u32 {
	return rotate_left32(x, 15) ~ rotate_left32(x, 13) ~ (x >> 10)
}

@(private="file")
SHA512_F1 :: proc(x: u64) -> u64 {
	return rotate_left64(x, 36) ~ rotate_left64(x, 30) ~ rotate_left64(x, 25)
}

@(private="file")
SHA512_F2 :: proc(x: u64) -> u64 {
	return rotate_left64(x, 50) ~ rotate_left64(x, 46) ~ rotate_left64(x, 23)
}

@(private="file")
SHA512_F3 :: proc(x: u64) -> u64 {
	return rotate_left64(x, 63) ~ rotate_left64(x, 56) ~ (x >> 7)
}

@(private="file")
SHA512_F4 :: proc(x: u64) -> u64 {
	return rotate_left64(x, 45) ~ rotate_left64(x, 3) ~ (x >> 6)
}

@(private="file")
sha2_transf_256 :: proc(inout ctx: Context_256, data: []u8) {
	w: [SHA256_ROUNDS]u32
	wv: [8]u32
	t1, t2: u32

	CURR_BLOCK_SIZE :: BLOCK_SIZE_256

	data := data
	for len(data) >= CURR_BLOCK_SIZE {
		for i in 0..<16 {
			w[i] = get_u32be(data[i*4:])
		}

		for i in 16..<SHA256_ROUNDS {
			w[i] = SHA256_F4(w[i-2]) + w[i-7] + SHA256_F3(w[i-15]) + w[i-16]
		}

		for i in 0..<8 {
			wv[i] = ctx.h[i]
		}

		for i in 0..<SHA256_ROUNDS {
			t1 = wv[7] + SHA256_F2(wv[4]) + SHA256_CH(wv[4], wv[5], wv[6]) + SHA256_K[i] + w[i]
			t2 = SHA256_F1(wv[0]) + SHA256_MAJ(wv[0], wv[1], wv[2])
			wv[7] = wv[6]
			wv[6] = wv[5]
			wv[5] = wv[4]
			wv[4] = wv[3] + t1
			wv[3] = wv[2]
			wv[2] = wv[1]
			wv[1] = wv[0]
			wv[0] = t1 + t2
		}

		for i in 0..<8 {
			ctx.h[i] += wv[i]
		}

		data = data[CURR_BLOCK_SIZE:]
	}
}

@(private="file")
sha2_transf_512 :: proc(inout ctx: Context_512, data: []u8) {
	w: [SHA512_ROUNDS]u64
	wv: [8]u64
	t1, t2: u64

	CURR_BLOCK_SIZE :: BLOCK_SIZE_512

	data := data
	for len(data) >= CURR_BLOCK_SIZE {
		for i in 0..<16 {
			w[i] = get_u64be(data[i*8:])
		}

		for i in 16..<SHA512_ROUNDS {
			w[i] = SHA512_F4(w[i-2]) + w[i-7] + SHA512_F3(w[i-15]) + w[i-16]
		}

		for i in 0..<8 {
			wv[i] = ctx.h[i]
		}

		for i in 0..<SHA512_ROUNDS {
			t1 = wv[7] + SHA512_F2(wv[4]) + SHA512_CH(wv[4], wv[5], wv[6]) + SHA512_K[i] + w[i]
			t2 = SHA512_F1(wv[0]) + SHA512_MAJ(wv[0], wv[1], wv[2])
			wv[7] = wv[6]
			wv[6] = wv[5]
			wv[5] = wv[4]
			wv[4] = wv[3] + t1
			wv[3] = wv[2]
			wv[2] = wv[1]
			wv[1] = wv[0]
			wv[0] = t1 + t2
		}

		for i in 0..<8 {
			ctx.h[i] += wv[i]
		}

		data = data[CURR_BLOCK_SIZE:]
	}
}
