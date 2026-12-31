package hash

// Little endian numbers at the start of `b`.
@(private)
read_u32le :: proc(b: []u8) -> u32 {
	return u32(b[0]) | u32(b[1])<<8 | u32(b[2])<<16 | u32(b[3])<<24
}

@(private)
read_u64le :: proc(b: []u8) -> u64 {
	return u64(read_u32le(b)) | u64(read_u32le(b[4:]))<<32
}

// Upstream's lanes add up the same sums; this is its loop for what does not fill them.
adler32 :: proc(data: []byte, seed := u32(1)) -> u32 {
	ADLER_CONST :: 65521
	LANES       :: 16
	MAX_CHUNKS  :: 4096

	if len(data) == 0 {
		return seed
	}

	a, b: u64 = u64(seed)&0xFFFF, u64(seed)>>16
	buf := data

	for len(buf) > 0 {
		n := min(len(buf), MAX_CHUNKS*LANES)
		for v in buf[:n] {
			a += u64(v)
			b += a
		}
		a %= ADLER_CONST
		b %= ADLER_CONST
		buf = buf[n:]
	}
	return u32(b%ADLER_CONST)<<16 | u32(a%ADLER_CONST)
}

djb2 :: proc(data: []byte, seed := u32(5381)) -> u32 {
	hash: u32 = seed
	for b in data {
		hash = (hash << 5) + hash + u32(b) // hash * 33 + u32(b)
	}
	return hash
}

djbx33a :: proc(data: []byte, seed := u32(5381)) -> (result: [16]byte) {
	state := [4]u32{seed, seed, seed, seed}

	s: u32 = 0
	for p in data {
		state[s] = (state[s] << 5) + state[s] + u32(p) // hash * 33 + u32(b)
		s = (s + 1) & 3
	}

	for i in 0..<16 {
		result[i] = u8(state[i/4] >> uint(8*(i%4)))
	}
	return
}

// If you have a choice, prefer fnv32a
fnv32_no_a :: proc(data: []byte, seed := u32(0x811c9dc5)) -> u32 {
	h: u32 = seed
	for b in data {
		h = (h * 0x01000193) ~ u32(b)
	}
	return h
}

fnv32 :: fnv32_no_a // NOTE(bill): Not a fan of these aliases but seems necessary
fnv64 :: fnv64_no_a // NOTE(bill): Not a fan of these aliases but seems necessary

// If you have a choice, prefer fnv64a
fnv64_no_a :: proc(data: []byte, seed := u64(0xcbf29ce484222325)) -> u64 {
	h: u64 = seed
	for b in data {
		h = (h * 0x100000001b3) ~ u64(b)
	}
	return h
}
fnv32a :: proc(data: []byte, seed := u32(0x811c9dc5)) -> u32 {
	h: u32 = seed
	for b in data {
		h = (h ~ u32(b)) * 0x01000193
	}
	return h
}

fnv64a :: proc(data: []byte, seed := u64(0xcbf29ce484222325)) -> u64 {
	h: u64 = seed
	for b in data {
		h = (h ~ u64(b)) * 0x100000001b3
	}
	return h
}

jenkins :: proc(data: []byte, seed := u32(0)) -> u32 {
	hash: u32 = seed
	for b in data {
		hash += u32(b)
		hash += hash << 10
		hash ~= hash >> 6
	}
	hash += hash << 3
	hash ~= hash >> 11
	hash += hash << 15
	return hash
}

murmur32 :: proc(data: []byte, seed := u32(0x9747b28c)) -> u32 {
	c1_32: u32 : 0xcc9e2d51
	c2_32: u32 : 0x1b873593

	h1: u32 = seed
	nblocks := len(data) / 4

	for i in 0..<nblocks {
		k1 := read_u32le(data[4*i:])

		k1 *= c1_32
		k1 = (k1 << 15) | (k1 >> 17)
		k1 *= c2_32

		h1 ~= k1
		h1 = (h1 << 13) | (h1 >> 19)
		h1 = h1*5 + 0xe6546b64
	}

	tail := data[nblocks*4:]
	k1: u32
	if len(tail) >= 3 {
		k1 ~= u32(tail[2]) << 16
	}
	if len(tail) >= 2 {
		k1 ~= u32(tail[1]) << 8
	}
	if len(tail) >= 1 {
		k1 ~= u32(tail[0])
		k1 *= c1_32
		k1 = (k1 << 15) | (k1 >> 17)
		k1 *= c2_32
		h1 ~= k1
	}

	h1 ~= u32(len(data))

	h1 ~= h1 >> 16
	h1 *= 0x85ebca6b
	h1 ~= h1 >> 13
	h1 *= 0xc2b2ae35
	h1 ~= h1 >> 16

	return h1
}

// See https://github.com/aappleby/smhasher/blob/master/src/MurmurHash2.cpp#L96
murmur64a :: proc(data: []byte, seed := u64(0x9747b28c)) -> u64 {
	m :: 0xc6a4a7935bd1e995
	r :: 47

	h: u64 = seed ~ (u64(len(data)) * m)
	nblocks := len(data) / 8

	for i in 0..<nblocks {
		k := read_u64le(data[8*i:])

		k *= m
		k ~= k >> r
		k *= m

		h ~= k
		h *= m
	}

	offset := nblocks * 8

	tail := len(data) & 7
	if tail >= 7 { h ~= u64(data[offset+6]) << 48 }
	if tail >= 6 { h ~= u64(data[offset+5]) << 40 }
	if tail >= 5 { h ~= u64(data[offset+4]) << 32 }
	if tail >= 4 { h ~= u64(data[offset+3]) << 24 }
	if tail >= 3 { h ~= u64(data[offset+2]) << 16 }
	if tail >= 2 { h ~= u64(data[offset+1]) << 8 }
	if tail >= 1 {
		h ~= u64(data[offset+0])
		h *= m
	}

	h ~= h >> r
	h *= m
	h ~= h >> r

	return h
}

// See https://github.com/aappleby/smhasher/blob/master/src/MurmurHash2.cpp#L140
murmur64b :: proc(data: []byte, seed := u64(0x9747b28c)) -> u64 {
	m :: 0x5bd1e995
	r :: 24

	h1 := u32(seed) ~ u32(len(data))
	h2 := u32(seed) >> 32

	len := len(data)
	i := 0

	for len >= 8 {
		k1, k2: u32
		k1 = read_u32le(data[4*i:]); i += 1
		k1 *= m
		k1 ~= k1 >> r
		k1 *= m
		h1 *= m
		h1 ~= k1
		len -= 4

		k2 = read_u32le(data[4*i:]); i += 1
		k2 *= m
		k2 ~= k2 >> r
		k2 *= m
		h2 *= m
		h2 ~= k2
		len -= 4
	}

	if len >= 4 {
		k1: u32
		k1 = read_u32le(data[4*i:]); i += 1
		k1 *= m
		k1 ~= k1 >> r
		k1 *= m
		h1 *= m
		h1 ~= k1
		len -= 4
	}

	data8 := data[4*i:]
	if len >= 3 {
		h2 ~= u32(data8[2]) << 16
	}
	if len >= 2 {
		h2 ~= u32(data8[1]) << 8
	}
	if len >= 1 {
		h2 ~= u32(data8[0])
		h2 *= m
	}

	h1 ~= h2 >> 18
	h1 *= m
	h2 ~= h1 >> 22
	h2 *= m
	h1 ~= h2 >> 17
	h1 *= m
	h2 ~= h1 >> 19
	h2 *= m

	return u64(h1)<<32 | u64(h2)
}

sdbm :: proc(data: []byte, seed := u32(0)) -> u32 {
	hash: u32 = seed
	for b in data {
		hash = u32(b) + (hash << 6) + (hash << 16) - hash
	}
	return hash
}
