// SHA-256 (FIPS 180-4).
package hash

// What has been fed so far. It is plain data: a copy goes on from the same point on its own.
Sha256 :: struct {
	state:  [8]u32,
	block:  [64]u8, // the part of the next block that is there already
	length: u64,    // in bytes
}

sha256_start :: proc() -> Sha256 {
	h: Sha256
	h.state = [8]u32{0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19}
	return h
}

sha256_bytes :: proc(inout h: Sha256, bytes: []u8) { for x in bytes { feed(inout h, x) } }
sha256_text  :: proc(inout h: Sha256, s: string) { for i in 0..<len(s) { feed(inout h, s[i]) } }

// The digest of what was fed so far, in lowercase. More can be fed afterwards.
sha256_hex :: proc(h: Sha256) -> String {
	last := h
	bits := h.length * 8
	feed(inout last, 0x80)
	for last.length % 64 != 56 { feed(inout last, 0) }
	for i in 0..<8 { feed(inout last, u8(bits >> uint(56 - 8*i) & 0xff)) }
	digits := "0123456789abcdef"
	out := make([dynamic]u8, 0, 64)
	for word in last.state {
		for i in 0..<8 { append(inout out, digits[int(word >> uint(28 - 4*i) & 15)]) }
	}
	return String(sink out)
}

sha256 :: proc(s: string) -> String {
	h := sha256_start()
	sha256_text(inout h, s)
	return sha256_hex(h)
}

@(private)
feed :: proc(inout h: Sha256, x: u8) {
	h.block[int(h.length % 64)] = x
	h.length += 1
	if h.length % 64 == 0 { compress(inout h) }
}

@(private)
rotate :: proc(x: u32, n: uint) -> u32 { return x >> n | x << (32 - n) }

@(private)
compress :: proc(inout h: Sha256) {
	k := [64]u32{
		0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
		0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
		0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
		0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
		0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
		0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
		0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
		0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
	}
	w: [64]u32
	for i in 0..<16 { w[i] = u32(h.block[4*i])<<24 | u32(h.block[4*i+1])<<16 | u32(h.block[4*i+2])<<8 | u32(h.block[4*i+3]) }
	for i in 16..<64 {
		a, b := w[i-15], w[i-2]
		w[i] = w[i-16] + w[i-7] + (rotate(a, 7) ~ rotate(a, 18) ~ a>>3) + (rotate(b, 17) ~ rotate(b, 19) ~ b>>10)
	}
	s := h.state
	for i in 0..<64 {
		a, e := s[0], s[4]
		t := s[7] + (rotate(e, 6) ~ rotate(e, 11) ~ rotate(e, 25)) + (e & s[5] ~ (e ~ 0xffffffff) & s[6]) + k[i] + w[i]
		u := (rotate(a, 2) ~ rotate(a, 13) ~ rotate(a, 22)) + (a & s[1] ~ a & s[2] ~ s[1] & s[2])
		s[7], s[6], s[5], s[4] = s[6], s[5], e, s[3] + t
		s[3], s[2], s[1], s[0] = s[2], s[1], a, t + u
	}
	for i in 0..<8 { h.state[i] += s[i] }
}
