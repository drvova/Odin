// Bit operations: what upstream tests, everything there is for 8 bits, every value of 16 bits, and samples of the rest.
package main

import "core:fmt"
import "bits"

// Many results in one number. Each is mixed in by its place, so two that trade places are seen.
// It is an array because a slice of it can be handed on by who got one, in the text of both languages.
Digest :: [1]u64

add :: proc(inout d: []u64, x: u64) {
	d[0] = (d[0] ~ x) * 0x100000001b3
	d[0] ~= d[0] >> 29
}

add_bool :: proc(inout d: []u64, x: bool) { add(inout d[:], 1 if x else 0) }

Rng :: [1]u64

// The generator of upstream's tests.
splitmix64 :: proc(inout r: []u64) -> u64 {
	r[0] += 0x9e3779b97f4a7c15
	z := r[0]
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

// A number of any length, not nearly always one of 64 bits.
sample :: proc(inout r: []u64) -> u64 {
	x := splitmix64(inout r[:])
	return x >> uint(splitmix64(inout r[:])&63)
}

@(rodata)
EDGES_U32 := [13]u32{0, 1, 2, 3, 0xffff, 0x10000, 0x12345678, 0x7fffffff, 0x80000000, 0x80000001, 0xdeadbeef, 0xfffffffe, 0xffffffff}

@(rodata)
EDGES_U64 := [15]u64{
	0, 1, 2, 3, 0xffffffff, 0x100000000, 0x100000001, 0x0123456789abcdef, 0x7fffffffffffffff, 0x8000000000000000, 0x8000000000000001,
	0x80000000ffffffff, 0xdeadbeefcafebabe, 0xfffffffffffffffe, 0xffffffffffffffff,
}

// Offsets and lengths of fields. Those past the end of the integer are allowed: nothing is there.
@(rodata)
PLACES := [18]uint{0, 1, 2, 3, 7, 8, 9, 15, 16, 17, 31, 32, 33, 62, 63, 64, 65, 200}

@(rodata)
TURNS := [19]int{0, 1, -1, 3, -3, 7, 8, 15, 16, -17, 31, 32, 33, 63, 64, -64, 1000, max(int), min(int)}

// --- upstream's tests

Vectors :: [2]int // checked, failed

expect :: proc(inout v: []int, ok: bool) {
	v[0] += 1
	if !ok {
		v[1] += 1
	}
}

wide_mul_u64 :: proc(x, y: u64) -> (hi, lo: u64) {
	M :: 1<<32 - 1
	x0, x1 := x&M, x>>32
	y0, y1 := y&M, y>>32
	p00 := x0 * y0
	p01 := x0 * y1
	p10 := x1 * y0
	p11 := x1 * y1
	mid := (p00 >> 32) + (p01 & M) + (p10 & M)
	lo = (mid << 32) | (p00 & M)
	hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32)
	return
}

bit_length :: proc(x: u64) -> int {
	x, n := x, 0
	for x != 0 {
		x >>= 1
		n += 1
	}
	return n
}

is_pot :: proc(x: u64) -> bool {
	for k in uint(0)..<64 {
		if x == u64(1)<<k {
			return true
		}
	}
	return false
}

test_log2 :: proc(inout v: []int) {
	expect(inout v[:], bits.log2(u8(0)) == max(u8))
	expect(inout v[:], bits.log2(u16(0)) == max(u16))
	expect(inout v[:], bits.log2(u32(0)) == max(u32))
	expect(inout v[:], bits.log2(u64(0)) == max(u64))
	expect(inout v[:], bits.log2(uint(0)) == max(uint))
	for x in 1..=255 {
		expect(inout v[:], int(bits.log2(u8(x))) == bit_length(u64(x))-1)
	}
	for x in 1..=65535 {
		expect(inout v[:], int(bits.log2(u16(x))) == bit_length(u64(x))-1)
	}
}

test_rotate :: proc(inout v: []int) {
	turned := [8]u8{0b00001101, 0b00011010, 0b00110100, 0b01101000, 0b11010000, 0b10100001, 0b01000011, 0b10000110}
	for k in 0..<8 {
		expect(inout v[:], bits.rotate_left8(0b00001101, k) == turned[k])
		// rotate right = rotate left by negative amount
		expect(inout v[:], bits.rotate_left8(0b00001101, -k) == turned[(8-k)%8])
	}
	// As many single bit rotations as there are bits should result in the original number.
	for i in 0..<2 {
		step := 1 if i == 0 else -1
		r8 := u8(0b1101)
		for _ in 1..=8 {
			r8 = bits.rotate_left8(r8, step)
		}
		expect(inout v[:], r8 == 0b1101)
		r16 := u16(0b1101)
		for _ in 1..=16 {
			r16 = bits.rotate_left16(r16, step)
		}
		expect(inout v[:], r16 == 0b1101)
		r32 := u32(0b1101)
		for _ in 1..=32 {
			r32 = bits.rotate_left32(r32, step)
		}
		expect(inout v[:], r32 == 0b1101)
		r64 := u64(0b1101)
		for _ in 1..=64 {
			r64 = bits.rotate_left64(r64, step)
		}
		expect(inout v[:], r64 == 0b1101)
		r := uint(0b1101)
		for _ in 1..=64 {
			r = bits.rotate_left(r, step)
		}
		expect(inout v[:], r == 0b1101)
	}
}

test_insert_extract :: proc(inout v: []int) {
	// replace 1..=8 bits in a random 64-bit number at all possible offsets
	// extract them again, and compare to the original insert
	r := Rng{0x696e73}
	for pattern_to_insert in u64(1)..<255 {
		base := splitmix64(inout r[:])
		bit_count := uint(bits.len_u64(pattern_to_insert))
		max_offset := uint(64) - bit_count
		for offset in uint(0)..<max_offset {
			replaced := bits.bitfield_insert_u64(base, pattern_to_insert, offset, bit_count)
			extracted := bits.bitfield_extract_u64(replaced, offset, bit_count)
			// Test that the original number and the replaced number
			// are the same, except for the replaced bits
			mask := ~(u64(1<<bit_count-1) << offset)
			expect(inout v[:], extracted == pattern_to_insert && base&mask == replaced&mask)
		}
	}
}

test_add_sub_u32 :: proc(inout v: []int) {
	for x in EDGES_U32 {
		for y in EDGES_U32 {
			for c in u32(0)..=1 {
				s := u64(x) + u64(y) + u64(c)
				sum, carry := bits.add_u32(x, y, c)
				expect(inout v[:], sum == u32(s) && carry == u32(s>>32))
				d := i64(x) - i64(y) - i64(c)
				diff, borrow := bits.sub_u32(x, y, c)
				expect(inout v[:], diff == u32(d) && borrow == u32(1 if d < 0 else 0))
			}
		}
	}
}

test_add_sub_u64 :: proc(inout v: []int) {
	M :: 1<<32 - 1
	for x in EDGES_U64 {
		for y in EDGES_U64 {
			for c in u64(0)..=1 {
				lo := (x & M) + (y & M) + c
				hi := (x >> 32) + (y >> 32) + (lo >> 32)
				sum, carry := bits.add_u64(x, y, c)
				expect(inout v[:], sum == (hi<<32)|(lo&M) && carry == hi>>32)

				dlo := i64(x&M) - i64(y&M) - i64(c)
				lo_borrow := i64(1) if dlo < 0 else 0
				dhi := i64(x>>32) - i64(y>>32) - lo_borrow
				want_diff := (u64(dhi)&M)<<32 | (u64(dlo+lo_borrow<<32) & M)
				diff, borrow := bits.sub_u64(x, y, c)
				expect(inout v[:], diff == want_diff && borrow == u64(1 if dhi < 0 else 0))

				usum, ucarry := bits.add_uint(uint(x), uint(y), uint(c))
				expect(inout v[:], usum == uint(sum) && ucarry == uint(carry))
				udiff, uborrow := bits.sub_uint(uint(x), uint(y), uint(c))
				expect(inout v[:], udiff == uint(diff) && uborrow == uint(borrow))
			}
		}
	}
}

test_mul :: proc(inout v: []int) {
	for x in EDGES_U32 {
		for y in EDGES_U32 {
			p := u64(x) * u64(y)
			hi, lo := bits.mul_u32(x, y)
			expect(inout v[:], hi == u32(p>>32) && lo == u32(p))
		}
	}

	r := Rng{0x6d756c}
	xs: [dynamic]u64
	for x in EDGES_U64 {
		append(inout xs, x)
	}
	for _ in 0..<64 {
		append(inout xs, sample(inout r[:]))
	}
	for x in xs {
		for y in xs {
			want_hi, want_lo := wide_mul_u64(x, y)
			hi, lo := bits.mul_u64(x, y)
			expect(inout v[:], hi == want_hi && lo == want_lo)
			uhi, ulo := bits.mul_uint(uint(x), uint(y))
			expect(inout v[:], uhi == uint(hi) && ulo == uint(lo))
		}
	}
}

check_div_u64 :: proc(inout v: []int, hi, lo, y: u64) {
	q, r := bits.div_u64(hi, lo, y)
	ph, pl := wide_mul_u64(q, y)
	sl := pl + r
	sh := ph + (1 if sl < pl else 0)
	expect(inout v[:], r < y && sh == hi && sl == lo)
	uq, ur := bits.div_uint(uint(hi), uint(lo), uint(y))
	expect(inout v[:], uq == uint(q) && ur == uint(r))
}

test_div_u64 :: proc(inout v: []int) {
	for y in EDGES_U64 {
		if y == 0 {
			continue
		}
		his := [4]u64{0, 1, y/2, y-1}
		for hi in his {
			if hi >= y {
				continue
			}
			for lo in EDGES_U64 {
				check_div_u64(inout v[:], hi, lo, y)
			}
		}
	}

	r := Rng{0x646976}
	for _ in 0..<100000 {
		y := sample(inout r[:])
		if y == 0 {
			continue
		}
		hi := splitmix64(inout r[:]) % y
		lo := splitmix64(inout r[:])
		if splitmix64(inout r[:])&3 == 0 {
			hi = y - 1
		}
		check_div_u64(inout v[:], hi, lo, y)
	}
}

test_div_u32 :: proc(inout v: []int) {
	ys := [14]u32{1, 2, 3, 7, 10, 255, 256, 65535, 65536, 1<<31-1, 1<<31, 1<<31+1, max(u32)-1, max(u32)}
	los := [7]u32{0, 1, 2, 12345, 1<<31, max(u32)-1, max(u32)}
	for y in ys {
		his := [4]u32{0, 1, y/2, y-1}
		for hi in his {
			if hi >= y {
				continue
			}
			for lo in los {
				n := u64(hi)<<32 | u64(lo)
				q, r := bits.div_u32(hi, lo, y)
				expect(inout v[:], u64(q) == n/u64(y) && u64(r) == n%u64(y))
				check_div_u64(inout v[:], u64(hi), u64(lo), u64(y))
			}
		}
	}
}

test_len_and_powers :: proc(inout v: []int) {
	for x in 0..=255 {
		expect(inout v[:], bits.len_u8(u8(x)) == bit_length(u64(x)))
		expect(inout v[:], bits.is_power_of_two_u8(u8(x)) == is_pot(u64(x)))
		expect(inout v[:], bits.is_power_of_two_i8(i8(x)) == (x < 128 && is_pot(u64(x))))
	}
	for x in 0..=65535 {
		expect(inout v[:], bits.len_u16(u16(x)) == bit_length(u64(x)))
		expect(inout v[:], bits.is_power_of_two_u16(u16(x)) == is_pot(u64(x)))
		expect(inout v[:], bits.is_power_of_two_i16(i16(x)) == (x < 32768 && is_pot(u64(x))))
	}

	values: [dynamic]u64
	append(inout values, 0)
	append(inout values, max(u64))
	for k in uint(0)..<64 {
		p := u64(1) << k
		near := [8]u64{p, p-1, p+1, p|1, max(u64)>>k, 0-p, 1-p, max(u64)-p}
		for x in near {
			append(inout values, x)
		}
	}
	for x in values {
		expect(inout v[:], bits.len_u64(x) == bit_length(x))
		expect(inout v[:], bits.len_u32(u32(x)) == bit_length(u64(u32(x))))
		expect(inout v[:], bits.len_uint(uint(x)) == bit_length(x))
		expect(inout v[:], bits.is_power_of_two_u64(x) == is_pot(x))
		expect(inout v[:], bits.is_power_of_two_i64(i64(x)) == (i64(x) > 0 && is_pot(x)))
		expect(inout v[:], bits.is_power_of_two_u32(u32(x)) == is_pot(u64(u32(x))))
		expect(inout v[:], bits.is_power_of_two_i32(i32(x)) == (i32(x) > 0 && is_pot(u64(u32(x)))))
		expect(inout v[:], bits.is_power_of_two_uint(uint(x)) == is_pot(x))
		expect(inout v[:], bits.is_power_of_two_int(int(x)) == (int(x) > 0 && is_pot(x)))
	}
}

// Upstream looks at the bytes, which takes `transmute`. These are the numbers with those bytes on a little endian machine.
test_endian :: proc(inout v: []int) {
	for x in 0..=255 {
		b := u8(x)
		expect(inout v[:], bits.to_be_u8(b) == b && bits.to_le_u8(b) == b && bits.from_be_u8(b) == b && bits.from_le_u8(b) == b)
	}
	expect(inout v[:], bits.to_be_u16(0x0102) == 0x0201 && bits.to_le_u16(0x0102) == 0x0102)
	expect(inout v[:], bits.from_be_u16(0x0201) == 0x0102 && bits.from_le_u16(0x0102) == 0x0102)
	expect(inout v[:], bits.to_be_u32(0x01020304) == 0x04030201 && bits.to_le_u32(0x01020304) == 0x01020304)
	expect(inout v[:], bits.from_be_u32(0x04030201) == 0x01020304 && bits.from_le_u32(0x01020304) == 0x01020304)
	expect(inout v[:], bits.to_be_u64(0x0102030405060708) == 0x0807060504030201 && bits.to_le_u64(0x0102030405060708) == 0x0102030405060708)
	expect(inout v[:], bits.from_be_u64(0x0807060504030201) == 0x0102030405060708 && bits.from_le_u64(0x0102030405060708) == 0x0102030405060708)
	expect(inout v[:], bits.to_be_uint(0x0102030405060708) == 0x0807060504030201 && bits.to_le_uint(0x0102030405060708) == 0x0102030405060708)
	expect(inout v[:], bits.from_be_uint(0x0807060504030201) == 0x0102030405060708 && bits.from_le_uint(0x0102030405060708) == 0x0102030405060708)
}

test_bitfield_extract_signed :: proc(inout v: []int) {
	for c in 0..<256 {
		x := i8(c)
		for offset in uint(0)..=9 {
			for n in uint(0)..=9 {
				field := (i32(x) >> offset) & (i32(1)<<n - 1)
				if n > 0 && (field>>(n-1))&1 != 0 {
					field -= i32(1) << n
				}
				expect(inout v[:], bits.bitfield_extract_i8(x, offset, n) == i8(field))
			}
		}
	}
	expect(inout v[:], bits.bitfield_extract_i16(-1, 2, 15) == -1)
	expect(inout v[:], bits.bitfield_extract_i32(min(i32), 31, 1) == -1)
	expect(inout v[:], bits.bitfield_extract_i64(min(i64), 1, 64) == min(i64)>>1)
	expect(inout v[:], bits.bitfield_extract_int(min(int), 64+6, 5) == -1)
	expect(inout v[:], bits.bitfield_extract_int(max(int), 64-3, 8) == 3)
}

report :: proc(name: string, v: Vectors) { fmt.println(name, "checked:", v[0], "vectors that failed:", v[1]) }

upstream_tests :: proc() {
	v: Vectors
	test_log2(inout v[:])
	report("log2", v)
	v = Vectors{}
	test_rotate(inout v[:])
	report("rotate", v)
	v = Vectors{}
	test_insert_extract(inout v[:])
	report("insert and extract", v)
	v = Vectors{}
	test_add_sub_u32(inout v[:])
	test_add_sub_u64(inout v[:])
	report("add and sub", v)
	v = Vectors{}
	test_mul(inout v[:])
	report("mul", v)
	v = Vectors{}
	test_div_u32(inout v[:])
	test_div_u64(inout v[:])
	report("div", v)
	v = Vectors{}
	test_len_and_powers(inout v[:])
	report("len and powers", v)
	v = Vectors{}
	test_endian(inout v[:])
	report("endian", v)
	v = Vectors{}
	test_bitfield_extract_signed(inout v[:])
	report("extract signed", v)
}

// --- the same calls, seen from outside

constants :: proc() {
	fmt.println(bits.U8_MIN, bits.U16_MIN, bits.U32_MIN, bits.U64_MIN, bits.UINT_MIN)
	fmt.println(bits.U8_MAX, bits.U16_MAX, bits.U32_MAX, u64(bits.U64_MAX), uint(bits.UINT_MAX))
	fmt.println(bits.I8_MIN, bits.I16_MIN, i64(bits.I32_MIN), i64(bits.I64_MIN), int(bits.INT_MIN))
	fmt.println(bits.I8_MAX, bits.I16_MAX, bits.I32_MAX, i64(bits.I64_MAX), int(bits.INT_MAX))
}

// What there is for every type of integer.
unary :: proc(inout d: []u64, x: $T) {
	add(inout d[:], u64(bits.count_ones(x)))
	add(inout d[:], u64(bits.count_zeros(x)))
	add(inout d[:], u64(bits.count_trailing_zeros(x)))
	add(inout d[:], u64(bits.count_leading_zeros(x)))
	add(inout d[:], u64(bits.trailing_zeros(x)))
	add(inout d[:], u64(bits.leading_zeros(x)))
	add(inout d[:], u64(bits.reverse_bits(x)))
}

pair :: proc(inout d: []u64, x, y: $T) {
	sum, a := bits.overflowing_add(x, y)
	add(inout d[:], u64(sum))
	add_bool(inout d[:], a)
	difference, b := bits.overflowing_sub(x, y)
	add(inout d[:], u64(difference))
	add_bool(inout d[:], b)
	product, c := bits.overflowing_mul(x, y)
	add(inout d[:], u64(product))
	add_bool(inout d[:], c)
}

eight_bits :: proc() {
	for i in 0..<256 {
		x, s := u8(i), i8(i)
		fmt.print(x, bits.count_ones(x), bits.count_zeros(x), bits.count_trailing_zeros(x), bits.count_leading_zeros(x), bits.reverse_bits(x), bits.log2(x), bits.len_u8(x), "")
		fmt.print(s, bits.count_ones(s), bits.count_zeros(s), bits.count_trailing_zeros(s), bits.count_leading_zeros(s), bits.reverse_bits(s), "")
		turned, unsigned, signed: Digest
		for k in -20..=20 {
			add(inout turned[:], u64(bits.rotate_left8(x, k)))
		}
		for j in 0..<256 {
			pair(inout unsigned[:], x, u8(j))
			pair(inout signed[:], s, i8(j))
		}
		fmt.printf("%016x %016x %016x\n", turned[0], unsigned[0], signed[0])
	}

	// Fields of all lengths at all offsets, and a bit beyond, of and in all values.
	others := [9]int{0, 1, 0x55, 0x7f, 0x80, 0xaa, 0xc3, 0xfe, 0xff}
	for offset in uint(0)..=9 {
		for n in uint(0)..=9 {
			d: Digest
			for i in 0..<256 {
				add(inout d[:], u64(bits.bitfield_extract_u8(u8(i), offset, n)))
				add(inout d[:], u64(bits.bitfield_extract_i8(i8(i), offset, n)))
				for other in others {
					add(inout d[:], u64(bits.bitfield_insert_u8(u8(i), u8(other), offset, n)))
					add(inout d[:], u64(bits.bitfield_insert_i8(i8(i), i8(other), offset, n)))
				}
			}
			fmt.printf("fields %d %d %016x\n", offset, n, d[0])
		}
	}
}

sixteen_bits :: proc() {
	r := Rng{16}
	d: Digest
	for i in 0..<65536 {
		x, s := u16(i), i16(i)
		unary(inout d[:], x)
		unary(inout d[:], s)
		add(inout d[:], u64(bits.byte_swap(x)))
		add(inout d[:], u64(bits.byte_swap(s)))
		add(inout d[:], u64(bits.log2(x)))
		add(inout d[:], u64(bits.rotate_left16(x, i%67-33)))
		add(inout d[:], u64(bits.from_be_u16(x)))
		add(inout d[:], u64(bits.from_le_u16(x)))
		add(inout d[:], u64(bits.to_be_u16(x)))
		add(inout d[:], u64(bits.to_le_u16(x)))
		add(inout d[:], u64(bits.len_u16(x)))
		add_bool(inout d[:], bits.is_power_of_two_u16(x))
		add_bool(inout d[:], bits.is_power_of_two_i16(s))
		y := u16(sample(inout r[:]))
		pair(inout d[:], x, y)
		pair(inout d[:], s, i16(y))
		if i%512 == 511 {
			fmt.printf("16 bits to %d %016x\n", i, d[0])
		}
	}
}

one_32 :: proc(inout d: []u64, x: u32) {
	unary(inout d[:], x)
	unary(inout d[:], i32(x))
	add(inout d[:], u64(bits.byte_swap(x)))
	add(inout d[:], u64(bits.byte_swap(i32(x))))
	add(inout d[:], u64(bits.log2(x)))
	add(inout d[:], u64(bits.len_u32(x)))
	for k in TURNS {
		add(inout d[:], u64(bits.rotate_left32(x, k)))
	}
	add(inout d[:], u64(bits.from_be_u32(x)))
	add(inout d[:], u64(bits.from_le_u32(x)))
	add(inout d[:], u64(bits.to_be_u32(x)))
	add(inout d[:], u64(bits.to_le_u32(x)))
	add_bool(inout d[:], bits.is_power_of_two_u32(x))
	add_bool(inout d[:], bits.is_power_of_two_i32(i32(x)))
}

one_64 :: proc(inout d: []u64, x: u64) {
	unary(inout d[:], x)
	unary(inout d[:], i64(x))
	unary(inout d[:], uint(x))
	unary(inout d[:], int(x))
	add(inout d[:], u64(bits.byte_swap(x)))
	add(inout d[:], u64(bits.byte_swap(i64(x))))
	add(inout d[:], u64(bits.byte_swap(uint(x))))
	add(inout d[:], u64(bits.byte_swap(int(x))))
	add(inout d[:], u64(bits.log2(x)))
	add(inout d[:], u64(bits.log2(uint(x))))
	add(inout d[:], u64(bits.len_u64(x)))
	add(inout d[:], u64(bits.len_uint(uint(x))))
	for k in TURNS {
		add(inout d[:], u64(bits.rotate_left64(x, k)))
		add(inout d[:], u64(bits.rotate_left(uint(x), k)))
	}
	add(inout d[:], u64(bits.from_be_u64(x)))
	add(inout d[:], u64(bits.from_le_u64(x)))
	add(inout d[:], u64(bits.to_be_u64(x)))
	add(inout d[:], u64(bits.to_le_u64(x)))
	add(inout d[:], u64(bits.from_be_uint(uint(x))))
	add(inout d[:], u64(bits.from_le_uint(uint(x))))
	add(inout d[:], u64(bits.to_be_uint(uint(x))))
	add(inout d[:], u64(bits.to_le_uint(uint(x))))
	add_bool(inout d[:], bits.is_power_of_two_u64(x))
	add_bool(inout d[:], bits.is_power_of_two_i64(i64(x)))
	add_bool(inout d[:], bits.is_power_of_two_uint(uint(x)))
	add_bool(inout d[:], bits.is_power_of_two_int(int(x)))
}

two_32 :: proc(inout d: []u64, x, y, carry: u32) {
	pair(inout d[:], x, y)
	pair(inout d[:], i32(x), i32(y))
	sum, carry_out := bits.add_u32(x, y, carry)
	add(inout d[:], u64(sum))
	add(inout d[:], u64(carry_out))
	diff, borrow_out := bits.sub_u32(x, y, carry)
	add(inout d[:], u64(diff))
	add(inout d[:], u64(borrow_out))
	hi, lo := bits.mul_u32(x, y)
	add(inout d[:], u64(hi))
	add(inout d[:], u64(lo))
	if x < y {
		quo, rem := bits.div_u32(x, carry, y)
		add(inout d[:], u64(quo))
		add(inout d[:], u64(rem))
	}
}

two_64 :: proc(inout d: []u64, x, y, carry: u64) {
	pair(inout d[:], x, y)
	pair(inout d[:], i64(x), i64(y))
	pair(inout d[:], uint(x), uint(y))
	pair(inout d[:], int(x), int(y))
	sum, carry_out := bits.add_u64(x, y, carry)
	add(inout d[:], sum)
	add(inout d[:], carry_out)
	diff, borrow_out := bits.sub_u64(x, y, carry)
	add(inout d[:], diff)
	add(inout d[:], borrow_out)
	usum, ucarry_out := bits.add_uint(uint(x), uint(y), uint(carry))
	add(inout d[:], u64(usum))
	add(inout d[:], u64(ucarry_out))
	udiff, uborrow_out := bits.sub_uint(uint(x), uint(y), uint(carry))
	add(inout d[:], u64(udiff))
	add(inout d[:], u64(uborrow_out))
	hi, lo := bits.mul_u64(x, y)
	add(inout d[:], hi)
	add(inout d[:], lo)
	uhi, ulo := bits.mul_uint(uint(x), uint(y))
	add(inout d[:], u64(uhi))
	add(inout d[:], u64(ulo))
	if x < y {
		quo, rem := bits.div_u64(x, carry, y)
		add(inout d[:], quo)
		add(inout d[:], rem)
		uquo, urem := bits.div_uint(uint(x), uint(carry), uint(y))
		add(inout d[:], u64(uquo))
		add(inout d[:], u64(urem))
	}
}

wide :: proc() {
	for x in EDGES_U32 {
		ones: Digest
		one_32(inout ones[:], x)
		fmt.printf("32 bits %08x %016x", x, ones[0])
		for y in EDGES_U32 {
			d: Digest
			two_32(inout d[:], x, y, 0)
			two_32(inout d[:], x, y, 1)
			two_32(inout d[:], x, y, max(u32))
			fmt.printf(" %016x", d[0])
		}
		fmt.println()
	}
	for x in EDGES_U64 {
		ones: Digest
		one_64(inout ones[:], x)
		fmt.printf("64 bits %016x %016x", x, ones[0])
		for y in EDGES_U64 {
			d: Digest
			two_64(inout d[:], x, y, 0)
			two_64(inout d[:], x, y, 1)
			two_64(inout d[:], x, y, max(u64))
			fmt.printf(" %016x", d[0])
		}
		fmt.println()
	}
	// Every single bit.
	for k in uint(0)..<64 {
		d: Digest
		one_32(inout d[:], u32(u64(1)<<k))
		one_64(inout d[:], u64(1)<<k)
		one_64(inout d[:], u64(1)<<k-1)
		fmt.printf("bit %d %016x\n", k, d[0])
	}

	r := Rng{3264}
	d: Digest
	for i in 1..=4000 {
		x, y, z := sample(inout r[:]), sample(inout r[:]), splitmix64(inout r[:])
		one_32(inout d[:], u32(x))
		one_64(inout d[:], x)
		two_32(inout d[:], u32(x), u32(y), u32(z))
		two_64(inout d[:], x, y, z)
		if i%40 == 0 {
			fmt.printf("samples to %d %016x\n", i, d[0])
		}
	}
}

fields :: proc() {
	r := Rng{99}
	for offset in PLACES {
		for n in PLACES {
			d: Digest
			for _ in 0..<12 {
				x, y := splitmix64(inout r[:]), splitmix64(inout r[:])
				add(inout d[:], u64(bits.bitfield_extract_u16(u16(x), offset, n)))
				add(inout d[:], u64(bits.bitfield_extract_u32(u32(x), offset, n)))
				add(inout d[:], bits.bitfield_extract_u64(x, offset, n))
				add(inout d[:], u64(bits.bitfield_extract_uint(uint(x), offset, n)))
				add(inout d[:], u64(bits.bitfield_extract_i16(i16(x), offset, n)))
				add(inout d[:], u64(bits.bitfield_extract_i32(i32(x), offset, n)))
				add(inout d[:], u64(bits.bitfield_extract_i64(i64(x), offset, n)))
				add(inout d[:], u64(bits.bitfield_extract_int(int(x), offset, n)))
				add(inout d[:], u64(bits.bitfield_insert_u16(u16(x), u16(y), offset, n)))
				add(inout d[:], u64(bits.bitfield_insert_u32(u32(x), u32(y), offset, n)))
				add(inout d[:], bits.bitfield_insert_u64(x, y, offset, n))
				add(inout d[:], u64(bits.bitfield_insert_uint(uint(x), uint(y), offset, n)))
				add(inout d[:], u64(bits.bitfield_insert_i16(i16(x), i16(y), offset, n)))
				add(inout d[:], u64(bits.bitfield_insert_i32(i32(x), i32(y), offset, n)))
				add(inout d[:], u64(bits.bitfield_insert_i64(i64(x), i64(y), offset, n)))
				add(inout d[:], u64(bits.bitfield_insert_int(int(x), int(y), offset, n)))
			}
			fmt.printf("wide fields %d %d %016x\n", offset, n, d[0])
		}
	}
}

main :: proc() {
	upstream_tests()
	constants()
	eight_bits()
	sixteen_bits()
	wide()
	fields()
}
