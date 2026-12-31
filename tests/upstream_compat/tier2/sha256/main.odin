// SHA-2: what upstream tests, the NIST examples, and the same message in every kind of chunk.
package main

import "core:fmt"
import "sha2"

Vector :: struct {
	bits:   int, // 257 is SHA-512/256
	digest: string,
	text:   string,
}

// tests/core/crypto/test_core_crypto_hash.odin
@(rodata)
VECTORS := [18]Vector{
	{224, "d14a028c2a3a2bc9476102bb288234c415a2b01f828ea62ac5b3e42f", ""},
	{224, "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7", "abc"},
	{224, "75388b16512776cc5dba5da1fd890150b0c6455cb4f58b1952522525", "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"},
	{224, "c97ca9a559850ce97a04a96def6d99a9e0e0e2ab14e6b8df265fc0b3", "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu"},
	{256, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", ""},
	{256, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "abc"},
	{256, "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1", "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"},
	{256, "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1", "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu"},
	{384, "38b060a751ac96384cd9327eb1b1e36a21fdb71114be07434c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b", ""},
	{384, "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7", "abc"},
	{384, "3391fdddfc8dc7393707a65b1b4709397cf8b1d162af05abfe8f450de5f36bc6b0455a8520bc4e6f5fe95b1fe3c8452b", "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"},
	{384, "09330c33f71147e83d192fc782cd1b4753111b173b3b05d22fa08086e3b0f712fcc7c71a557e2db966c3e9fa91746039", "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu"},
	{512, "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e", ""},
	{512, "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f", "abc"},
	{512, "204a8fc6dda82f0a0ced7beb8e08a41657c16ef468b228a8279be331a703c33596fd15c13b1b07f9aa1d3bea57789ca031ad85c7a71dd70354ec631238ca3445", "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"},
	{512, "8e959b75dae313da8cf4f72814fc143f8f7779c6eb9f7fa17299aeadb6889018501d289e4900f7e4331b99dec4b5433ac7d329eeb6dd26545e96e55b874be909", "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu"},
	{257, "53048e2681941ef99b2e29b76b4c7dabe4c2d0c634fc6d46e0e2f13107e7af23", "abc"},
	{257, "3928e184fb8690f840da3988121d31be65cb9d3ef83ee6146feac861e19b563a", "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu"},
}

print_digest :: proc(name: string, digest: []u8) {
	fmt.print(name)
	for x in digest {
		fmt.printf("%02x", x)
	}
	fmt.println()
}

// The digest of `data`, fed in chunks of `chunk` bytes, or in chunks that keep growing if that is 0.
digest_256 :: proc(bits: int, data: []u8, chunk: int) -> [32]u8 {
	ctx: sha2.Context_256
	out: [32]u8
	if bits == 224 {
		sha2.init_224(inout ctx)
	} else {
		sha2.init_256(inout ctx)
	}
	n := chunk
	for at := 0; at < len(data); at += n {
		if chunk == 0 {
			n += 1
		}
		sha2.update_256(inout ctx, data[at:min(at+n, len(data))])
	}
	sha2.final_256(inout ctx, inout out[:bits/8])
	return out
}

digest_512 :: proc(bits: int, data: []u8, chunk: int) -> [64]u8 {
	ctx: sha2.Context_512
	out: [64]u8
	size := bits / 8
	switch bits {
	case 257:
		sha2.init_512_256(inout ctx)
		size = 32
	case 384:
		sha2.init_384(inout ctx)
	case:
		sha2.init_512(inout ctx)
	}
	n := chunk
	for at := 0; at < len(data); at += n {
		if chunk == 0 {
			n += 1
		}
		sha2.update_512(inout ctx, data[at:min(at+n, len(data))])
	}
	sha2.final_512(inout ctx, inout out[:size])
	return out
}

// The bytes that upstream's streaming tests have no vector for: any will do, as long as they are the same.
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

all_digests :: proc(name: string, data: []u8, chunk: int) {
	fmt.println(name, len(data), chunk)
	a := digest_256(224, data, chunk)
	print_digest("  224 ", a[:28])
	b := digest_256(256, data, chunk)
	print_digest("  256 ", b[:])
	c := digest_512(257, data, chunk)
	print_digest("  512/256 ", c[:32])
	d := digest_512(384, data, chunk)
	print_digest("  384 ", d[:48])
	e := digest_512(512, data, chunk)
	print_digest("  512 ", e[:])
}

main :: proc() {
	failed := 0
	for i in 0..<len(VECTORS) {
		v := VECTORS[i]
		data := bytes_of(v.text)
		for chunk in 0..<9 {
			size := v.bits / 8
			out := digest_512(v.bits, data[:], chunk) if v.bits > 256 else [64]u8{}
			if v.bits <= 256 {
				small := digest_256(v.bits, data[:], chunk)
				for j in 0..<32 {
					out[j] = small[j]
				}
			}
			digits := "0123456789abcdef"
			same := len(v.digest) == 2*size
			for j in 0..<size {
				same = same && digits[out[j]>>4] == v.digest[2*j] && digits[out[j]&15] == v.digest[2*j+1]
			}
			if !same {
				failed += 1
			}
			if chunk == 0 {
				print_digest("vector ", out[:size])
			}
		}
	}
	fmt.println("vectors that failed:", failed)

	// Around both block sizes and where the length still fits into the last block.
	lengths := [?]int{0, 1, 55, 56, 57, 63, 64, 65, 111, 112, 113, 119, 120, 127, 128, 129, 191, 192, 255, 256, 257, 1000}
	for n in lengths {
		data := noise(n)
		all_digests("whole", data[:], max(n, 1))
	}
	data := noise(3000)
	chunks := [?]int{0, 1, 3, 63, 64, 65, 127, 128, 129, 1000}
	for chunk in chunks {
		all_digests("chunks", data[:], chunk)
	}

	// The NIST example of a million times "a", in chunks that match no block.
	ctx: sha2.Context_256
	sha2.init_256(inout ctx)
	piece: [997]u8
	for i in 0..<len(piece) {
		piece[i] = 'a'
	}
	for left := 1000000; left > 0; left -= len(piece) {
		sha2.update_256(inout ctx, piece[:min(left, len(piece))])
	}
	// The digest so far leaves the context as it was.
	out: [32]u8
	sha2.final_256(inout ctx, inout out[:], true)
	print_digest("million ", out[:])
	piece[0] = 'b'
	sha2.update_256(inout ctx, piece[:1])
	copied: sha2.Context_256
	sha2.clone_256(inout copied, ctx)
	sha2.final_256(inout ctx, inout out[:])
	print_digest("and one ", out[:])
	sha2.final_256(inout copied, inout out[:])
	print_digest("cloned  ", out[:])
	fmt.println(ctx.is_initialized, ctx.length, ctx.h[0])
}
