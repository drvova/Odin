// tests/core/hash/test_core_hash.odin, with every `u128` as its upper and lower half.
package main

import "hash"

V32 :: struct {
	text: string,
	hash: u32,
}
V64 :: struct {
	text: string,
	hash: u64,
}
Seeded_V32 :: struct {
	text: string,
	seed: u32,
	hash: u32,
}
Seeded_V128 :: struct {
	text:      string,
	seed:      u32,
	high, low: u64,
}

@(rodata)
ADLER32 := [6]V32{
	{"", 0x00000001},
	{"a", 0x00620062},
	{"abc", 0x024d0127},
	{"Hello", 0x058c01f5},
	{"world", 0x06a60229},
	{"Hello, world!", 0x205e048a},
}

@(rodata)
DJB2 := [6]V32{
	{"", 5381}, // Initial seed
	{"a", 0x0002b606},
	{"abc", 0x0b885c8b},
	{"Hello", 0x0d4f2079},
	{"world", 0x10a7356d},
	{"Hello, world!", 0xe18796ae},
}

@(rodata)
FNV32 := [6]V32{
	{"", 0x811c9dc5},
	{"a", 0x050c5d7e},
	{"abc", 0x439c2f4b},
	{"Hello", 0x3726bd47},
	{"world", 0x9b8e862f},
	{"Hello, world!", 0xe84ead66},
}

@(rodata)
FNV64 := [6]V64{
	{"", 0xcbf29ce484222325},
	{"a", 0xaf63bd4c8601b7be},
	{"abc", 0xd8dcca186bafadcb},
	{"Hello", 0xfa365282a44c0ba7},
	{"world", 0x3ec0cf0cc4a6540f},
	{"Hello, world!", 0x6519bd6389aaa166},
}

@(rodata)
FNV32A := [6]V32{
	{"", 0x811c9dc5},
	{"a", 0xe40c292c},
	{"abc", 0x1a47e90b},
	{"Hello", 0xf55c314b},
	{"world", 0x37a3e893},
	{"Hello, world!", 0xed90f094},
}

@(rodata)
FNV64A := [6]V64{
	{"", 0xcbf29ce484222325},
	{"a", 0xaf63dc4c8601ec8c},
	{"abc", 0xe71fa2190541574b},
	{"Hello", 0x63f0bfacf2c00f6b},
	{"world", 0x4f59ff5e730c8af3},
	{"Hello, world!", 0x38d1334144987bf4},
}

@(rodata)
CRC32 := [6]V32{
	{"", 0x00000000},
	{"a", 0xe8b7be43},
	{"abc", 0x352441c2},
	{"Hello", 0xf7d18982},
	{"world", 0x3a771143},
	{"Hello, world!", 0xebe6c6e6},
}

@(rodata)
MURMUR32 := [6]V32{
	{"", 0xebb6c228},
	{"a", 0x7fa09ea6},
	{"abc", 0xc84a62dd},
	{"Hello", 0xec73fdbe},
	{"world", 0xd7f8a5f2},
	{"Hello, world!", 0x24884cba},
}

@(rodata)
MURMUR64A := [6]V64{
	{"", 0x8397626cd6895052},
	{"a", 0xe96b6245652273ae},
	{"abc", 0xa9316c8740c81414},
	{"Hello", 0x89cc3a85a7045a4f},
	{"world", 0xf030e222b1f740f6},
	{"Hello, world!", 0x710583fa7f802a84},
}

@(rodata)
CRC16_CCITT := [6]V32{
	{"", 0x0000},
	{"abc", 0x9dd6},
	{"Hello", 0xcbd6},
	{"world", 0x2363},
	{"Hello, world!", 0x7ade},
	{"\x70\x6a\x77", 0x3299}, // ECMA-167, 7.2.6 Descriptor CRC
}

@(rodata)
CRC64_TEXTS := [2]string{"123456789", "This is a test of the emergency broadcast system."}

@(rodata)
CRC64 := [2][4]u64{
	{
		0x6c40df5f0b497347, // ECMA-182,
		0x995dc9bbdf1939fa, // XZ
		0x46a5a9388a5beffe, // ISO 3306
		0xb90956c775a41001, // ISO 3306, input and output inverted
	},
	{
		0x344fe1d09c983d13, // ECMA-182
		0x27db187fc15bbc72, // XZ
		0x187184d744afc49e, // ISO 3306
		0xe7fcf1006b503b61, // ISO 3306, input and output inverted
	},
}

@(rodata)
MURMUR3_X86_32 := [9]Seeded_V32{
	{"", 0x0, 0x00000000},
	{"", 0x1, 0x514e28b7},
	{"", 0xffffffff, 0x81f16f39},
	{"test", 0x0, 0xba6bd213},
	{"test", 0x9747b28c, 0x704b81dc},
	{"Hello, world!", 0x0, 0xc0363e43},
	{"Hello, world!", 0x9747b28c, 0x24884cba},
	{"The quick brown fox jumps over the lazy dog", 0x0, 0x2e4ff723},
	{"The quick brown fox jumps over the lazy dog", 0x9747b28c, 0x2fa826cd},
}

@(rodata)
MURMUR3_X86_128 := [9]Seeded_V128{
	{"", 0x0, 0x0, 0x0},
	{"", 0x1, 0x88c4adec54d201b9, 0x54d201b954d201b9},
	{"", 0xffffffff, 0x051e08a9989d49f7, 0x989d49f7989d49f7},
	{"test", 0x0, 0x6f02ef30550c7d68, 0x550c7d68550c7d68},
	{"test", 0x9747b28c, 0x0bcc5d99d98130f9, 0xd98130f9d98130f9},
	{"Hello, world!", 0x0, 0x26acdba7f0638dfc, 0x402b42630afdd4c3},
	{"Hello, world!", 0x9747b28c, 0x756d5460bb872216, 0xb7d48b7c53c8c636},
	{"The quick brown fox jumps over the lazy dog", 0x0, 0x2f1583c3ecee2c67, 0x5d7bf66ce5e91d2c},
	{"The quick brown fox jumps over the lazy dog", 0x9747b28c, 0x8ad4d55e4cb86171, 0x8ea73a9ccdb6793e},
}

@(rodata)
MURMUR3_X64_128 := [9]Seeded_V128{
	{"", 0x0, 0x0, 0x0},
	{"", 0x1, 0x4610abe56eff5cb5, 0x51622daa78f83583},
	{"", 0xffffffff, 0x6af1df4d9d3bc9ec, 0x857421121ee6446b},
	{"test", 0x0, 0xac7d28cc74bde19d, 0x9a128231f9bd4d82},
	{"test", 0x9747b28c, 0xa066a6b76c553018, 0x64a6e65666d07937},
	{"Hello, world!", 0x0, 0xf1512dd1d2d665df, 0x2c326650a8f3c564},
	{"Hello, world!", 0x9747b28c, 0xedc485d662a8392e, 0xf85e7e7631d576ba},
	{"The quick brown fox jumps over the lazy dog", 0x0, 0xe34bbc7bbc071b6c, 0x7a433ca9c49a9347},
	{"The quick brown fox jumps over the lazy dog", 0x9747b28c, 0x738a7f3bd2633121, 0xf94573727ec016e5},
}

// How often what came out is not what was expected, and how much of it there was.
Tally :: struct {
	checked: int,
	failed:  int,
}

expect :: proc(inout tally: Tally, name: string, got, want: u64) {
	tally.checked += 1
	if got != want {
		tally.failed += 1
		// A broken table would fill the screen.
		if tally.failed <= 20 {
			fail(name, got, want)
		}
	}
}

hash_vectors :: proc() -> int {
	t: Tally
	for i in 0..<6 {
		b := bytes_of(ADLER32[i].text)
		expect(inout t, "adler32", u64(hash.adler32(b[:])), u64(ADLER32[i].hash))
		expect(inout t, "djb2", u64(hash.djb2(b[:])), u64(DJB2[i].hash))
		expect(inout t, "fnv32_no_a", u64(hash.fnv32_no_a(b[:])), u64(FNV32[i].hash))
		expect(inout t, "fnv32", u64(hash.fnv32(b[:])), u64(FNV32[i].hash))
		expect(inout t, "fnv64_no_a", hash.fnv64_no_a(b[:]), FNV64[i].hash)
		expect(inout t, "fnv64", hash.fnv64(b[:]), FNV64[i].hash)
		expect(inout t, "fnv32a", u64(hash.fnv32a(b[:])), u64(FNV32A[i].hash))
		expect(inout t, "fnv64a", hash.fnv64a(b[:]), FNV64A[i].hash)
		expect(inout t, "crc32", u64(hash.crc32(b[:])), u64(CRC32[i].hash))
		expect(inout t, "murmur32", u64(hash.murmur32(b[:])), u64(MURMUR32[i].hash))
		expect(inout t, "murmur64a", hash.murmur64a(b[:]), MURMUR64A[i].hash)
		c := bytes_of(CRC16_CCITT[i].text)
		expect(inout t, "crc16_ccitt_0x1021", u64(hash.crc16_ccitt_0x1021(c[:])), u64(CRC16_CCITT[i].hash))
	}
	for i in 0..<2 {
		b := bytes_of(CRC64_TEXTS[i])
		expect(inout t, "crc64_ecma_182", hash.crc64_ecma_182(b[:]), CRC64[i][0])
		expect(inout t, "crc64_xz", hash.crc64_xz(b[:]), CRC64[i][1])
		expect(inout t, "crc64_iso_3306", hash.crc64_iso_3306(b[:]), CRC64[i][2])
		expect(inout t, "crc64_iso_3306_inverse", hash.crc64_iso_3306_inverse(b[:]), CRC64[i][3])
	}
	for i in 0..<9 {
		v := MURMUR3_X86_32[i]
		b := bytes_of(v.text)
		expect(inout t, "murmur3_x86_32", u64(hash.murmur3_x86_32(b[:], v.seed)), u64(v.hash))
		w := MURMUR3_X86_128[i]
		x86 := hash.murmur3_x86_128(b[:], w.seed)
		expect(inout t, "murmur3_x86_128 high", x86.high, w.high)
		expect(inout t, "murmur3_x86_128 low", x86.low, w.low)
		w = MURMUR3_X64_128[i]
		x64 := hash.murmur3_x64_128(b[:], w.seed)
		expect(inout t, "murmur3_x64_128 high", x64.high, w.high)
		expect(inout t, "murmur3_x64_128 low", x64.low, w.low)
	}
	return report("vectors of hash", t)
}

adler32_reference :: proc(data: []u8, seed: u32) -> u32 {
	a, b := u64(seed&0xFFFF), u64(seed>>16)
	for v in data {
		a = (a + u64(v)) % 65521
		b = (b + a) % 65521
	}
	return u32(b)<<16 | u32(a)
}

crc32_bitwise :: proc(data: []u8, seed: u32) -> u32 {
	crc := ~seed
	for b in data {
		crc ~= u32(b)
		for _ in 0..<8 {
			crc = (crc >> 1) ~ (0xedb88320 if crc&1 != 0 else 0)
		}
	}
	return ~crc
}

crc64_xz_bitwise :: proc(data: []u8, seed: u64) -> u64 {
	crc := ~seed
	for b in data {
		crc ~= u64(b)
		for _ in 0..<8 {
			crc = (crc >> 1) ~ (0xc96c5795d7870f42 if crc&1 != 0 else 0)
		}
	}
	return ~crc
}

// Upstream's tests against the definitions of the sums, with fewer lengths where a definition is slow.
hash_references :: proc() -> int {
	t: Tally
	data := noise(4096 + 16)
	for n in 0..<600 {
		chunk := data[n%3:][:n]
		expect(inout t, "adler32 by length", u64(hash.adler32(chunk)), u64(adler32_reference(chunk, 1)))
	}
	seeds := [3]u32{1, 0x12345678, 0xFFF0FFF0}
	ones: [dynamic]u8
	for _ in 0..<65536+5 {
		append(inout ones, 0xFF)
	}
	lengths := [?]int{5551, 5552, 5553, 65535, 65536, 65537, 65541}
	for n in lengths {
		for seed in seeds {
			expect(inout t, "adler32 of 0xFF", u64(hash.adler32(ones[:n], seed)), u64(adler32_reference(ones[:n], seed)))
		}
	}

	x := u32(88172645)
	for n in 0..=400 {
		x ~= x << 13
		x ~= x >> 17
		x ~= x << 5
		seed := x if n&1 != 0 else 0
		input := data[n%16:][:n]
		expect(inout t, "crc32 by length", u64(hash.crc32(input, seed)), u64(crc32_bitwise(input, seed)))
		wide := u64(seed)<<32 | u64(~seed)
		expect(inout t, "crc64_xz by length", hash.crc64_xz(input, wide), crc64_xz_bitwise(input, wide))
	}
	expect(inout t, "crc32 whole", u64(hash.crc32(data[:])), u64(crc32_bitwise(data[:], 0)))
	expect(inout t, "crc32 in two", u64(hash.crc32(data[1234:], hash.crc32(data[:1234]))), u64(hash.crc32(data[:])))
	expect(inout t, "crc64_xz whole", hash.crc64_xz(data[:]), crc64_xz_bitwise(data[:], 0))
	expect(inout t, "crc64_xz in two", hash.crc64_xz(data[1234:], hash.crc64_xz(data[:1234])), hash.crc64_xz(data[:]))

	whole := hash.crc32(data[:3000])
	splits := [?]int{0, 1, 15, 16, 17, 64, 255, 1024, 2999, 3000}
	for split in splits {
		a := hash.crc32(data[:split])
		b := hash.crc32(data[split:3000])
		expect(inout t, "crc32_combine", u64(hash.crc32_combine(a, b, 3000-split)), u64(whole))
	}
	expect(inout t, "crc32_combine of nothing", u64(hash.crc32_combine(0x352441c2, 0, 0)), 0x352441c2)

	// One byte less, as many as, and one more than there are to copy.
	for length in 0..=140 {
		for extra in 0..<3 {
			input := data[length%16:][:length]
			size := max(length+extra-1, 0)
			start := length * 5 % 16
			n := min(size, length)
			dst: [200]u8
			for i in 0..<len(dst) {
				dst[i] = 0xa5
			}
			got := hash.crc32_copy(inout dst[start:start+size], input, u32(length))
			expect(inout t, "crc32_copy", u64(got), u64(hash.crc32(input[:n], u32(length))))
			wrong := 0
			for i in 0..<len(dst) {
				want := input[i-start] if i >= start && i < start+n else 0xa5
				if dst[i] != want {
					wrong += 1
				}
			}
			expect(inout t, "crc32_copy, bytes", u64(wrong), 0)
		}
	}
	// Copied in pieces, each with the sum so far as its seed.
	copied: [4096+16]u8
	running := u32(0)
	for at := 0; at < len(data); at += 777 {
		running = hash.crc32_copy(inout copied[at:], data[at:min(at+777, len(data))], running)
	}
	expect(inout t, "crc32_copy in pieces", u64(running), u64(hash.crc32(data[:])))
	wrong := 0
	for i in 0..<len(copied) {
		if copied[i] != data[i] {
			wrong += 1
		}
	}
	expect(inout t, "crc32_copy in pieces, bytes", u64(wrong), 0)
	return report("references of hash", t)
}
