// Every function of the port over edge values, the bounds between its ways through the code, and samples from a small
// generator. Results are printed as bits, or folded into a digest for each block of samples.
//
// Without the flag, sin, cos, exp and pow of upstream are those of the C library.
// stock: -define:ODIN_MATH_PURE=true
package main

import "core:fmt"
import "math"

// The names from `Sincos` on have two results.
Unary :: enum {
	Sin,
	Cos,
	Tan,
	Asin,
	Acos,
	Atan,
	Sinh,
	Cosh,
	Tanh,
	Asinh,
	Acosh,
	Atanh,
	Exp,
	Ln,
	Log2,
	Log10,
	Log1p,
	Pow10,
	Sqrt,
	Cbrt,
	Erf,
	Erfc,
	Gamma,
	Trunc,
	Round,
	Floor,
	Ceil,
	Sign,
	To_Radians,
	To_Degrees,
	Logb,
	Saturate,
	Sincos,
	Modf,
	Lgamma,
	Frexp,
	Normalize,
	Ilogb,
	Classify,
}

Binary :: enum {
	Pow,
	Atan2,
	Hypot,
	Mod,
	Remainder,
	Copy_Sign,
	Nextafter,
	Log,
	Wrap,
	Angle_Diff,
	Step,
	Bias,
	Gain,
}

Kind :: enum {
	Any,           // any bits
	Near_One,      // 2**-4 up to 2**7
	Wide,          // 2**-40 up to 2**41
	Quarter_Turns, // next to multiples of pi/2
	Halves,        // next to multiples of 1/2
	Exponents,     // where exp neither overflows nor underflows, and a bit beyond
	Around_One,
	Powers_Of_Two,
	Subnormal,
}

SAMPLES :: 1024
BLOCK   :: 256

@(rodata)
PAIRS := [10][2]Kind{
	{.Any, .Any}, {.Near_One, .Near_One}, {.Wide, .Near_One}, {.Wide, .Exponents}, {.Around_One, .Wide},
	{.Any, .Near_One}, {.Halves, .Halves}, {.Subnormal, .Near_One}, {.Near_One, .Halves}, {.Any, .Quarter_Turns},
}

@(rodata)
BOUNDS := [78]f64{
	5e-324, 2.2250738585072014e-308, 0h0080000000000000, 0h1000000000000000, 0h3b90000000000000,
	0h3c60000000000000, 0h3c70000000000000, 0h3c90000000000000, 1e-9, 0h3e20000000000000, 0h3e30000000000000,
	0h3e40000000000000, 0h3e50000000000000, 1e-6, 0.2316, 0.23163214, 0.25, 0.2928932188134524,
	0.41421356237309503, 0.5, 0.625, 0.66, 0.7071067811865476, 0.7316, 0.7853981633974483, 0.84375, 0.9, 0.975,
	1.0, 1.2316321449683623, 1.25, 1.4616321449683622, 1.7316321449683623, 2.0, 2.414213562373095,
	2.857142857142857, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 22.0, 28.0, 33.0, 38.0, 44.014845965556525, 45.0,
	88.02969193111305, 88.72283905206835, 103.0, 143.01608, 150.0, 170.5, 171.6243769563027, 180.0, 200.0, 308.0,
	323.0, 354.5, 709.0, 709.782712893384, 710.0, 710.4758600739439, 745.1332191019411, 746.0, 1048576.0,
	16777216.0, 268435456.0, 0h4330000000000000, 0h4340000000000000, 0h4380000000000000, 0h4390000000000000,
	0h43e0000000000000, 0h43f0000000000000, 0h47efffffe0000000, 0h7fd0000000000000, 0h7fefffffffffffff,
}

NAN :: u64(0xdeaddeaddeaddead)

Random :: struct {
	x: u64,
}

next :: proc(inout r: Random) -> u64 {
	x := r.x
	x ~= x << 13
	x ~= x >> 7
	x ~= x << 17
	r.x = x
	return x * 0x2545f4914f6cdd1d
}

// Four words for one sample: by value, since stock Odin cannot lend on what was lent to it.
words :: proc(inout r: Random) -> (w: [4]u64) {
	x := r.x
	for i in 0..<len(w) {
		x ~= x << 13
		x ~= x >> 7
		x ~= x << 17
		w[i] = x * 0x2545f4914f6cdd1d
	}
	r.x = x
	return
}

fold :: proc(h, a, b: u64) -> u64 {
	h := (h ~ a) * 0x100000001b3
	h = (h ~ h>>29 ~ b) * 0x100000001b3
	return h ~ h>>32
}

show_64 :: proc(x: u64) {
	if x == NAN {
		fmt.print("nan ")
	} else {
		fmt.printf("%016x ", x)
	}
}

show_32 :: proc(x: u64) {
	if x == NAN {
		fmt.print("nan ")
	} else {
		fmt.printf("%08x ", x)
	}
}

// One word for every NaN, since IEEE 754 leaves its sign and payload open.
key_f64 :: proc(x: f64) -> u64 {
	return NAN if x != x else u64(math.f64_bits(x))
}

unary_f64 :: proc(f: Unary, x: f64) -> (u64, u64) {
	switch f {
	case .Sin:
		return key_f64(math.sin_f64(x)), 0
	case .Cos:
		return key_f64(math.cos_f64(x)), 0
	case .Tan:
		return key_f64(math.tan_f64(x)), 0
	case .Asin:
		return key_f64(math.asin_f64(x)), 0
	case .Acos:
		return key_f64(math.acos_f64(x)), 0
	case .Atan:
		return key_f64(math.atan(x)), 0
	case .Sinh:
		return key_f64(math.sinh(x)), 0
	case .Cosh:
		return key_f64(math.cosh(x)), 0
	case .Tanh:
		return key_f64(math.tanh(x)), 0
	case .Asinh:
		return key_f64(math.asinh(x)), 0
	case .Acosh:
		return key_f64(math.acosh(x)), 0
	case .Atanh:
		return key_f64(math.atanh(x)), 0
	case .Exp:
		return key_f64(math.exp_f64(x)), 0
	case .Ln:
		return key_f64(math.ln_f64(x)), 0
	case .Log2:
		return key_f64(math.log2_f64(x)), 0
	case .Log10:
		return key_f64(math.log10_f64(x)), 0
	case .Log1p:
		return key_f64(math.log1p_f64(x)), 0
	case .Pow10:
		return key_f64(math.pow10_f64(x)), 0
	case .Sqrt:
		return key_f64(math.sqrt_f64(x)), 0
	case .Cbrt:
		return key_f64(math.cbrt_f64(x)), 0
	case .Erf:
		return key_f64(math.erf_f64(x)), 0
	case .Erfc:
		return key_f64(math.erfc_f64(x)), 0
	case .Gamma:
		return key_f64(math.gamma_f64(x)), 0
	case .Trunc:
		return key_f64(math.trunc_f64(x)), 0
	case .Round:
		return key_f64(math.round_f64(x)), 0
	case .Floor:
		return key_f64(math.floor_f64(x)), 0
	case .Ceil:
		return key_f64(math.ceil_f64(x)), 0
	case .Sign:
		return key_f64(math.sign_f64(x)), 0
	case .To_Radians:
		return key_f64(math.to_radians_f64(x)), 0
	case .To_Degrees:
		return key_f64(math.to_degrees_f64(x)), 0
	case .Logb:
		return key_f64(math.logb_f64(x)), 0
	case .Saturate:
		// Which zero `max(-0.0, 0)` is depends on the machine; adding 0 makes it the positive one.
		return key_f64(math.saturate(x)+0), 0
	case .Sincos:
		a, b := math.sincos_f64(x)
		return key_f64(a), key_f64(b)
	case .Modf:
		a, b := math.modf_f64(x)
		return key_f64(a), key_f64(b)
	case .Lgamma:
		a, b := math.lgamma_f64(x)
		return key_f64(a), u64(b)
	case .Frexp:
		a, b := math.frexp_f64(x)
		return key_f64(a), u64(b)
	case .Normalize:
		a, b := math.normalize_f64(x)
		return key_f64(a), u64(b)
	case .Ilogb:
		return u64(math.ilogb_f64(x)), 1 if math.sign_bit_f64(x) else 0
	case .Classify:
		flags := 1 if math.is_nan_f64(x) else 0
		flags += 2 if math.is_inf_f64(x) else 0
		flags += 4 if math.is_inf_f64(x, 1) else 0
		flags += 8 if math.is_inf_f64(x, -1) else 0
		return u64(math.classify_f64(x)), u64(flags)
	}
	return 0, 0
}

binary_f64 :: proc(f: Binary, x, y: f64) -> u64 {
	switch f {
	case .Pow:
		return key_f64(math.pow_f64(x, y))
	case .Atan2:
		return key_f64(math.atan2_f64(x, y))
	case .Hypot:
		return key_f64(math.hypot_f64(x, y))
	case .Mod:
		return key_f64(math.mod_f64(x, y))
	case .Remainder:
		return key_f64(math.remainder_f64(x, y))
	case .Copy_Sign:
		return key_f64(math.copy_sign_f64(x, y))
	case .Nextafter:
		return key_f64(math.nextafter_f64(x, y))
	case .Log:
		return key_f64(math.log_f64(x, y))
	case .Wrap:
		return key_f64(math.wrap(x, y))
	case .Angle_Diff:
		return key_f64(math.angle_diff(x, y))
	case .Step:
		return key_f64(math.step(x, y))
	case .Bias:
		return key_f64(math.bias(x, y))
	case .Gain:
		return key_f64(math.gain(x, y))
	}
	return 0
}

@(rodata)
EDGES_64 := [31]u64{
	0x0000000000000000, 0x0000000000000001, 0x0000000000000002, 0x000fffffffffffff,
	0x0010000000000000, 0x0010000000000001, 0x3e40000000000000, 0x3fdfffffffffffff,
	0x3fe0000000000000, 0x3fe0000000000001, 0x3fefffffffffffff, 0x3ff0000000000000,
	0x3ff0000000000001, 0x3ff8000000000000, 0x3ff921fb54442d18, 0x4000000000000000,
	0x4004000000000000, 0x4008000000000000, 0x4014000000000000, 0x4024000000000000,
	0x4059000000000000, 0x4086280000000000, 0x432fffffffffffff, 0x4330000000000001,
	0x4340000000000000, 0x43e0000000000000, 0x4480f0cf064dd592, 0x74f5e0c8b2b8e8a5,
	0x7fe0000000000000, 0x7fefffffffffffff, 0x7ff0000000000000,
}

// Every edge, then every edge negated, then NaN.
edge_f64 :: proc(i: int) -> f64 {
	if i == 2*len(EDGES_64) {
		return math.f64_from_bits(0x7ff8000000000001)
	}
	bits := EDGES_64[i%len(EDGES_64)]
	return math.f64_from_bits(bits if i < len(EDGES_64) else bits|1<<63)
}

// `x` moved by `steps` in the order of the numbers of its sign.
ulps_f64 :: proc(x: f64, steps: int) -> f64 {
	return quiet_f64(u64(i64(math.f64_bits(x)) + i64(steps)))
}

// The number of these bits. A signaling NaN becomes a quiet one: what `min` and `max` make of it is up to the machine.
quiet_f64 :: proc(bits: u64) -> f64 {
	x := math.f64_from_bits(bits)
	return math.f64_from_bits(0x7ff8000000000001) if x != x else x
}

// 2**e, times 1 up to 2, with any sign.
sized_f64 :: proc(w: [4]u64, low, high: int) -> f64 {
	bits := w[0]
	e := low + int(w[1]%u64(high-low+1))
	return math.f64_from_bits(u64(e+1023)<<52 | u64(bits>>12)&(1<<52-1) | u64(bits&1)<<63)
}

sample_f64 :: proc(w: [4]u64, kind: Kind) -> f64 {
	switch kind {
	case .Any:
		return quiet_f64(u64(w[0] >> 0))
	case .Near_One:
		return sized_f64(w, -4, 6)
	case .Wide:
		return sized_f64(w, -40, 40)
	case .Quarter_Turns:
		x := f64(f64(1+w[0]>>(34+w[1]%30)) * 1.5707963267948966)
		x = ulps_f64(x, int(w[2]%5)-2)
		return -x if w[3]&1 != 0 else x
	case .Halves:
		x := f64(1+w[0]>>(10+w[1]%53)) * 0.5
		x = ulps_f64(x, int(w[2]%3)-1)
		return -x if w[3]&1 != 0 else x
	case .Exponents:
		return (f64(w[0]>>40)/f64(1<<24) - 0.5) * 1500
	case .Around_One:
		x := ulps_f64(1, int(w[0]>>(40+w[1]%24))-int(w[2]>>(40+w[3]%24)))
		return -x if w[3]>>61 == 0 else x
	case .Powers_Of_Two:
		x := math.f64_from_bits(u64(w[0]%0x7ff) << 52)
		x = ulps_f64(x, int(w[1]%5)-2)
		return quiet_f64(math.f64_bits(x))
	case .Subnormal:
		bits := w[0]
		return math.f64_from_bits(u64(bits>>12>>(w[1]%52)) | u64(bits&1)<<63)
	}
	return 0
}

unary_sweep_f64 :: proc() {
	for n in 0..=int(Unary.Classify) {
		f := Unary(n)
		fmt.println("f64", f)
		for i in 0..=2*len(EDGES_64) {
			a, b := unary_f64(f, edge_f64(i))
			show_64(a)
			if f >= Unary.Sincos {
				show_64(b)
			}
			if i&7 == 7 {
				fmt.println()
			}
		}
		fmt.println()
		// The bounds between the ways through the code, with two neighbours on either side.
		for i in 0..<len(BOUNDS) {
			h := u64(0)
			for j in -2..=2 {
				x := ulps_f64(f64(BOUNDS[i]), j)
				a, b := unary_f64(f, x)
				h = fold(h, a, b)
				a, b = unary_f64(f, -x)
				h = fold(h, a, b)
			}
			fmt.printf("%016x ", h)
			if i&7 == 7 {
				fmt.println()
			}
		}
		fmt.println()
		r := Random{88172645463325252}
		for k in 0..=int(Kind.Subnormal) {
			kind := Kind(k)
			for _ in 0..<SAMPLES/BLOCK {
				h := u64(0)
				for _ in 0..<BLOCK {
					a, b := unary_f64(f, sample_f64(words(inout r), kind))
					h = fold(h, a, b)
				}
				fmt.printf("%016x ", h)
			}
			fmt.println(kind)
		}
	}
}

binary_sweep_f64 :: proc() {
	for n in 0..=int(Binary.Gain) {
		f := Binary(n)
		fmt.println("f64", f)
		for i in 0..=2*len(EDGES_64) {
			h := u64(0)
			for j in 0..=2*len(EDGES_64) {
				h = fold(h, binary_f64(f, edge_f64(i), edge_f64(j)), 0)
			}
			fmt.printf("%016x ", h)
			if i&7 == 7 {
				fmt.println()
			}
		}
		fmt.println()
		r := Random{88172645463325252}
		for pair in 0..<len(PAIRS) {
			kinds := PAIRS[pair]
			for _ in 0..<SAMPLES/BLOCK {
				h := u64(0)
				for _ in 0..<BLOCK {
					x := sample_f64(words(inout r), kinds[0])
					y := sample_f64(words(inout r), kinds[1])
					h = fold(h, binary_f64(f, x, y), 0)
				}
				fmt.printf("%016x ", h)
			}
			fmt.println(kinds[0], kinds[1])
		}
	}
}

// What takes more than two numbers, or an integer.
other_sweep_f64 :: proc() {
	r := Random{88172645463325252}
	fmt.println("f64 pow2")
	for e := -1080; e <= 1030; e += 1 {
		if e%97 == 0 {
			show_64(key_f64(math.pow2_f64(e)))
			show_64(key_f64(math.ldexp_f64(1.2345, e)))
		}
	}
	fmt.println()
	for block in 0..<16 {
		h: [10]u64
		for _ in 0..<64 {
			kind := Kind.Any if block < 3 else Kind.Near_One
			a := sample_f64(words(inout r), kind)
			b := sample_f64(words(inout r), kind)
			c := sample_f64(words(inout r), .Near_One)
			d := sample_f64(words(inout r), kind)
			e := sample_f64(words(inout r), .Near_One)
			h[0] = fold(h[0], key_f64(math.fmuladd_f64(a, b, c)), 0)
			h[1] = fold(h[1], key_f64(math.fmuladd_f64(a, b, -(a*b))), 0)
			h[2] = fold(h[2], key_f64(math.lerp(a, b, c)), 0)
			h[3] = fold(h[3], key_f64(math.unlerp(a, b, c)), 0)
			h[4] = fold(h[4], key_f64(math.smoothstep(a, b, c)), 0)
			h[5] = fold(h[5], key_f64(math.angle_lerp(a, b, c)), 0)
			h[6] = fold(h[6], key_f64(math.remap(a, b, c, d, e)), 0)
			h[7] = fold(h[7], key_f64(math.remap_clamped(a, b, c, d, e)+0), 0)
			n := int(next(inout r)%4600) - 2300
			h[8] = fold(h[8], key_f64(math.ldexp_f64(a, n)), 0)
			h[9] = fold(h[9], key_f64(math.pow10_f64(f64(n))), 0)
		}
		for x in h {
			fmt.printf("%016x ", x)
		}
		fmt.println()
	}
	values: [20]f64
	sums: [20]f64
	for i in 0..<len(values) {
		values[i] = sample_f64(words(inout r), .Near_One)
	}
	show_64(key_f64(math.sum(values[:])))
	show_64(key_f64(math.prod(values[:])))
	math.cumsum(inout sums[:], values[:])
	math.cumsum_inplace(inout values[:])
	for i in 0..<len(values) {
		show_64(key_f64(sums[i]))
		if sums[i] != values[i] {
			fmt.println("cumsum differs from cumsum_inplace")
		}
	}
	fmt.println()
}

// One word for every NaN, since IEEE 754 leaves its sign and payload open.
key_f32 :: proc(x: f32) -> u64 {
	return NAN if x != x else u64(math.f32_bits(x))
}

unary_f32 :: proc(f: Unary, x: f32) -> (u64, u64) {
	switch f {
	case .Sin:
		return key_f32(math.sin_f32(x)), 0
	case .Cos:
		return key_f32(math.cos_f32(x)), 0
	case .Tan:
		return key_f32(math.tan_f32(x)), 0
	case .Asin:
		return key_f32(math.asin_f32(x)), 0
	case .Acos:
		return key_f32(math.acos_f32(x)), 0
	case .Atan:
		return key_f32(math.atan(x)), 0
	case .Sinh:
		return key_f32(math.sinh(x)), 0
	case .Cosh:
		return key_f32(math.cosh(x)), 0
	case .Tanh:
		return key_f32(math.tanh(x)), 0
	case .Asinh:
		return key_f32(math.asinh(x)), 0
	case .Acosh:
		return key_f32(math.acosh(x)), 0
	case .Atanh:
		return key_f32(math.atanh(x)), 0
	case .Exp:
		return key_f32(math.exp_f32(x)), 0
	case .Ln:
		return key_f32(math.ln_f32(x)), 0
	case .Log2:
		return key_f32(math.log2_f32(x)), 0
	case .Log10:
		return key_f32(math.log10_f32(x)), 0
	case .Log1p:
		return key_f32(math.log1p_f32(x)), 0
	case .Pow10:
		return key_f32(math.pow10_f32(x)), 0
	case .Sqrt:
		return key_f32(math.sqrt_f32(x)), 0
	case .Cbrt:
		return key_f32(math.cbrt_f32(x)), 0
	case .Erf:
		return key_f32(math.erf_f32(x)), 0
	case .Erfc:
		return key_f32(math.erfc_f32(x)), 0
	case .Gamma:
		return key_f32(math.gamma_f32(x)), 0
	case .Trunc:
		return key_f32(math.trunc_f32(x)), 0
	case .Round:
		return key_f32(math.round_f32(x)), 0
	case .Floor:
		return key_f32(math.floor_f32(x)), 0
	case .Ceil:
		return key_f32(math.ceil_f32(x)), 0
	case .Sign:
		return key_f32(math.sign_f32(x)), 0
	case .To_Radians:
		return key_f32(math.to_radians_f32(x)), 0
	case .To_Degrees:
		return key_f32(math.to_degrees_f32(x)), 0
	case .Logb:
		return key_f32(math.logb_f32(x)), 0
	case .Saturate:
		// Which zero `max(-0.0, 0)` is depends on the machine; adding 0 makes it the positive one.
		return key_f32(math.saturate(x)+0), 0
	case .Sincos:
		a, b := math.sincos_f32(x)
		return key_f32(a), key_f32(b)
	case .Modf:
		a, b := math.modf_f32(x)
		return key_f32(a), key_f32(b)
	case .Lgamma:
		a, b := math.lgamma_f32(x)
		return key_f32(a), u64(b)
	case .Frexp:
		a, b := math.frexp_f32(x)
		return key_f32(a), u64(b)
	case .Normalize:
		a, b := math.normalize_f32(x)
		return key_f32(a), u64(b)
	case .Ilogb:
		return u64(math.ilogb_f32(x)), 1 if math.sign_bit_f32(x) else 0
	case .Classify:
		flags := 1 if math.is_nan_f32(x) else 0
		flags += 2 if math.is_inf_f32(x) else 0
		flags += 4 if math.is_inf_f32(x, 1) else 0
		flags += 8 if math.is_inf_f32(x, -1) else 0
		return u64(math.classify_f32(x)), u64(flags)
	}
	return 0, 0
}

binary_f32 :: proc(f: Binary, x, y: f32) -> u64 {
	switch f {
	case .Pow:
		return key_f32(math.pow_f32(x, y))
	case .Atan2:
		return key_f32(math.atan2_f32(x, y))
	case .Hypot:
		return key_f32(math.hypot_f32(x, y))
	case .Mod:
		return key_f32(math.mod_f32(x, y))
	case .Remainder:
		return key_f32(math.remainder_f32(x, y))
	case .Copy_Sign:
		return key_f32(math.copy_sign_f32(x, y))
	case .Nextafter:
		return key_f32(math.nextafter_f32(x, y))
	case .Log:
		return key_f32(math.log_f32(x, y))
	case .Wrap:
		return key_f32(math.wrap(x, y))
	case .Angle_Diff:
		return key_f32(math.angle_diff(x, y))
	case .Step:
		return key_f32(math.step(x, y))
	case .Bias:
		return key_f32(math.bias(x, y))
	case .Gain:
		return key_f32(math.gain(x, y))
	}
	return 0
}

@(rodata)
EDGES_32 := [31]u32{
	0x00000000, 0x00000001, 0x00000002, 0x007fffff,
	0x00800000, 0x00800001, 0x39800000, 0x3effffff,
	0x3f000000, 0x3f000001, 0x3f7fffff, 0x3f800000,
	0x3f800001, 0x3fc00000, 0x3fc90fdb, 0x40000000,
	0x40200000, 0x40400000, 0x40a00000, 0x41200000,
	0x42c80000, 0x42b17218, 0x4affffff, 0x4b000001,
	0x4b800000, 0x5f000000, 0x64078678, 0x7149f2ca,
	0x7f000000, 0x7f7fffff, 0x7f800000,
}

// Every edge, then every edge negated, then NaN.
edge_f32 :: proc(i: int) -> f32 {
	if i == 2*len(EDGES_32) {
		return math.f32_from_bits(0x7fc00000)
	}
	bits := EDGES_32[i%len(EDGES_32)]
	return math.f32_from_bits(bits if i < len(EDGES_32) else bits|1<<31)
}

// `x` moved by `steps` in the order of the numbers of its sign.
ulps_f32 :: proc(x: f32, steps: int) -> f32 {
	return quiet_f32(u32(i64(math.f32_bits(x)) + i64(steps)))
}

// The number of these bits. A signaling NaN becomes a quiet one: what `min` and `max` make of it is up to the machine.
quiet_f32 :: proc(bits: u32) -> f32 {
	x := math.f32_from_bits(bits)
	return math.f32_from_bits(0x7fc00000) if x != x else x
}

// 2**e, times 1 up to 2, with any sign.
sized_f32 :: proc(w: [4]u64, low, high: int) -> f32 {
	bits := w[0]
	e := low + int(w[1]%u64(high-low+1))
	return math.f32_from_bits(u32(e+127)<<23 | u32(bits>>12)&(1<<23-1) | u32(bits&1)<<31)
}

sample_f32 :: proc(w: [4]u64, kind: Kind) -> f32 {
	switch kind {
	case .Any:
		return quiet_f32(u32(w[0] >> 32))
	case .Near_One:
		return sized_f32(w, -4, 6)
	case .Wide:
		return sized_f32(w, -40, 40)
	case .Quarter_Turns:
		x := f32(f64(1+w[0]>>(34+w[1]%30)) * 1.5707963267948966)
		x = ulps_f32(x, int(w[2]%5)-2)
		return -x if w[3]&1 != 0 else x
	case .Halves:
		x := f32(1+w[0]>>(10+w[1]%53)) * 0.5
		x = ulps_f32(x, int(w[2]%3)-1)
		return -x if w[3]&1 != 0 else x
	case .Exponents:
		return (f32(w[0]>>40)/f32(1<<24) - 0.5) * 220
	case .Around_One:
		x := ulps_f32(1, int(w[0]>>(40+w[1]%24))-int(w[2]>>(40+w[3]%24)))
		return -x if w[3]>>61 == 0 else x
	case .Powers_Of_Two:
		x := math.f32_from_bits(u32(w[0]%0xff) << 23)
		x = ulps_f32(x, int(w[1]%5)-2)
		return quiet_f32(math.f32_bits(x))
	case .Subnormal:
		bits := w[0]
		return math.f32_from_bits(u32(bits>>41>>(w[1]%23)) | u32(bits&1)<<31)
	}
	return 0
}

unary_sweep_f32 :: proc() {
	for n in 0..=int(Unary.Classify) {
		f := Unary(n)
		fmt.println("f32", f)
		for i in 0..=2*len(EDGES_32) {
			a, b := unary_f32(f, edge_f32(i))
			show_32(a)
			if f >= Unary.Sincos {
				show_32(b)
			}
			if i&7 == 7 {
				fmt.println()
			}
		}
		fmt.println()
		// The bounds between the ways through the code, with two neighbours on either side.
		for i in 0..<len(BOUNDS) {
			h := u64(0)
			for j in -2..=2 {
				x := ulps_f32(f32(BOUNDS[i]), j)
				a, b := unary_f32(f, x)
				h = fold(h, a, b)
				a, b = unary_f32(f, -x)
				h = fold(h, a, b)
			}
			fmt.printf("%016x ", h)
			if i&7 == 7 {
				fmt.println()
			}
		}
		fmt.println()
		r := Random{88172645463325252}
		for k in 0..=int(Kind.Subnormal) {
			kind := Kind(k)
			for _ in 0..<SAMPLES/BLOCK {
				h := u64(0)
				for _ in 0..<BLOCK {
					a, b := unary_f32(f, sample_f32(words(inout r), kind))
					h = fold(h, a, b)
				}
				fmt.printf("%016x ", h)
			}
			fmt.println(kind)
		}
	}
}

binary_sweep_f32 :: proc() {
	for n in 0..=int(Binary.Gain) {
		f := Binary(n)
		fmt.println("f32", f)
		for i in 0..=2*len(EDGES_32) {
			h := u64(0)
			for j in 0..=2*len(EDGES_32) {
				h = fold(h, binary_f32(f, edge_f32(i), edge_f32(j)), 0)
			}
			fmt.printf("%016x ", h)
			if i&7 == 7 {
				fmt.println()
			}
		}
		fmt.println()
		r := Random{88172645463325252}
		for pair in 0..<len(PAIRS) {
			kinds := PAIRS[pair]
			for _ in 0..<SAMPLES/BLOCK {
				h := u64(0)
				for _ in 0..<BLOCK {
					x := sample_f32(words(inout r), kinds[0])
					y := sample_f32(words(inout r), kinds[1])
					h = fold(h, binary_f32(f, x, y), 0)
				}
				fmt.printf("%016x ", h)
			}
			fmt.println(kinds[0], kinds[1])
		}
	}
}

// What takes more than two numbers, or an integer.
other_sweep_f32 :: proc() {
	r := Random{88172645463325252}
	fmt.println("f32 pow2")
	for e := -160; e <= 135; e += 1 {
		if e%11 == 0 {
			show_32(key_f32(math.pow2_f32(e)))
			show_32(key_f32(math.ldexp_f32(1.2345, e)))
		}
	}
	fmt.println()
	for block in 0..<16 {
		h: [10]u64
		for _ in 0..<64 {
			kind := Kind.Any if block < 3 else Kind.Near_One
			a := sample_f32(words(inout r), kind)
			b := sample_f32(words(inout r), kind)
			c := sample_f32(words(inout r), .Near_One)
			d := sample_f32(words(inout r), kind)
			e := sample_f32(words(inout r), .Near_One)
			h[0] = fold(h[0], key_f32(math.fmuladd_f32(a, b, c)), 0)
			h[1] = fold(h[1], key_f32(math.fmuladd_f32(a, b, -(a*b))), 0)
			h[2] = fold(h[2], key_f32(math.lerp(a, b, c)), 0)
			h[3] = fold(h[3], key_f32(math.unlerp(a, b, c)), 0)
			h[4] = fold(h[4], key_f32(math.smoothstep(a, b, c)), 0)
			h[5] = fold(h[5], key_f32(math.angle_lerp(a, b, c)), 0)
			h[6] = fold(h[6], key_f32(math.remap(a, b, c, d, e)), 0)
			h[7] = fold(h[7], key_f32(math.remap_clamped(a, b, c, d, e)+0), 0)
			n := int(next(inout r)%600) - 300
			h[8] = fold(h[8], key_f32(math.ldexp_f32(a, n)), 0)
			h[9] = fold(h[9], key_f32(math.pow10_f32(f32(n))), 0)
		}
		for x in h {
			fmt.printf("%016x ", x)
		}
		fmt.println()
	}
	values: [20]f32
	sums: [20]f32
	for i in 0..<len(values) {
		values[i] = sample_f32(words(inout r), .Near_One)
	}
	show_32(key_f32(math.sum(values[:])))
	show_32(key_f32(math.prod(values[:])))
	math.cumsum(inout sums[:], values[:])
	math.cumsum_inplace(inout values[:])
	for i in 0..<len(values) {
		show_32(key_f32(sums[i]))
		if sums[i] != values[i] {
			fmt.println("cumsum differs from cumsum_inplace")
		}
	}
	fmt.println()
}

// `remap` for integers and the rest that has no floats in it.
integer_sweep :: proc() {
	r := Random{88172645463325252}
	fmt.println("integers")
	for block in 0..<24 {
		h: [8]u64
		for _ in 0..<32 {
			shift := next(inout r)%64 if block&1 != 0 else 0
			v: [5]u64
			for i in 0..<len(v) {
				v[i] = next(inout r) >> shift
			}
			h[0] = fold(h[0], u64(math.remap_integer(i64(v[0]), i64(v[1]), i64(v[2]), i64(v[3]), i64(v[4]))), 0)
			h[1] = fold(h[1], math.remap_integer(v[0], v[1], v[2], v[3], v[4]), 0)
			h[2] = fold(h[2], u64(math.remap_integer(i32(v[0]), i32(v[1]), i32(v[2]), i32(v[3]), i32(v[4]))), 0)
			h[3] = fold(h[3], u64(math.remap_integer(i8(v[0]), i8(v[1]), i8(v[2]), i8(v[3]), i8(v[4]))), 0)
			h[3] = fold(h[3], u64(math.remap_integer(i16(v[0]), i16(v[1]), i16(v[2]), i16(v[3]), i16(v[4]))), u64(math.remap_integer(u8(v[0]), u8(v[1]), u8(v[2]), u8(v[3]), u8(v[4]))))
			h[3] = fold(h[3], u64(math.remap_integer(u16(v[0]), u16(v[1]), u16(v[2]), u16(v[3]), u16(v[4]))), u64(math.remap_integer(u32(v[0]), u32(v[1]), u32(v[2]), u32(v[3]), u32(v[4]))))
			h[4] = fold(h[4], u64(math.remap_clamped_integer(i64(v[0]), i64(v[1]), i64(v[2]), i64(v[3]), i64(v[4]))), 0)
			h[5] = fold(h[5], u64(math.remap_clamped_integer(u16(v[0]), u16(v[1]), u16(v[2]), u16(v[3]), u16(v[4]))), 0)
			a, b := i64(v[0])>>1, i64(v[1])>>shift|1
			div, mod := math.floor_divmod(a, b)
			h[6] = fold(h[6], u64(div), u64(mod))
			h[6] = fold(h[6], u64(math.floor_div(a, b)), u64(math.floor_mod(a, b)))
			h[7] = fold(h[7], u64(math.gcd(a, b)), u64(math.lcm(a>>32, b>>32)))
			h[7] = fold(h[7], u64(math.next_power_of_two(int(a>>1))), u64(math.count_digits_of_base(a, 10)))
			h[7] = fold(h[7], u64(math.sign_i64(a)), 1 if math.sign_bit_i64(a) != math.sign_bit_int(int(b)) else 0)
			h[7] = fold(h[7], u64(math.sign_int(int(a))), u64(math.sign_i32(i32(b))) if math.sign_bit_i32(i32(b)) else 0)
		}
		for x in h {
			fmt.printf("%016x ", x)
		}
		fmt.println()
	}
	for n in 0..=40 {
		fmt.print(math.binomial(n, n/2), "")
	}
	fmt.println()
}

// The reduction of huge angles, which upstream exports.
reduce_sweep :: proc() {
	r := Random{88172645463325252}
	fmt.println("_trig_reduce_f64")
	for e := 0; e < 1024; e += 1 {
		h := u64(0)
		for _ in 0..<8 {
			j, z := math._trig_reduce_f64(abs(sized_f64(words(inout r), e, e)))
			h = fold(h, j, key_f64(z))
		}
		if e&7 == 0 {
			fmt.println()
		}
		fmt.printf("%016x ", h)
	}
	fmt.println()
}

// The constants, as f64 and, where they fit, as f32.
constants :: proc() {
	fmt.println("constants")
	floats := [?]f64{
		math.TAU, math.PI, math.E, math.e, math.SQRT_TWO, math.SQRT_THREE, math.SQRT_FIVE,
		math.LN2, math.LN10, math.RAD_PER_DEG, math.DEG_PER_RAD, math.F16_EPSILON, math.F16_MAX, math.F16_MIN,
		math.F32_EPSILON, math.F32_MAX, math.F32_MIN, math.F64_EPSILON, math.F64_MAX, math.F64_MIN, math.INF_F64,
		math.NEG_INF_F64,
	}
	for x in floats {
		show_64(key_f64(x))
	}
	fmt.println()
	narrow := [?]f32{
		math.TAU, math.PI, math.E, math.e, math.SQRT_TWO, math.SQRT_THREE, math.SQRT_FIVE,
		math.LN2, math.LN10, math.RAD_PER_DEG, math.DEG_PER_RAD, math.F16_EPSILON, math.F16_MAX, math.F16_MIN,
		math.F32_EPSILON, math.F32_MAX, math.F32_MIN, math.INF_F32, math.NEG_INF_F32,
	}
	for x in narrow {
		show_32(key_f32(x))
	}
	fmt.println()
	ints := [?]int{
		math.MAX_F64_PRECISION, math.MAX_F32_PRECISION, math.MAX_F16_PRECISION, math.F16_DIG, math.F16_MANT_DIG, math.F16_MAX_10_EXP,
		math.F16_MAX_EXP, math.F16_MIN_10_EXP, math.F16_MIN_EXP, math.F16_RADIX, math.F16_ROUNDS, math.F16_MASK,
		math.F16_SHIFT, math.F16_BIAS, math.F32_DIG, math.F32_MANT_DIG, math.F32_MAX_10_EXP, math.F32_MAX_EXP,
		math.F32_MIN_10_EXP, math.F32_MIN_EXP, math.F32_RADIX, math.F32_ROUNDS, math.F32_MASK, math.F32_SHIFT,
		math.F32_BIAS, math.F64_DIG, math.F64_MANT_DIG, math.F64_MAX_10_EXP, math.F64_MAX_EXP, math.F64_MIN_10_EXP,
		math.F64_MIN_EXP, math.F64_RADIX, math.F64_ROUNDS, math.F64_MASK, math.F64_SHIFT, math.F64_BIAS,
		math.F16_GUARD, math.F16_NORMALIZE, math.F32_GUARD, math.F32_NORMALIZE,
	}
	for n in ints {
		fmt.print(n, "")
	}
	fmt.println()
}

// Every exponent of `pow2` and of `ldexp`, with the results that are subnormal, zero or infinite.
exponent_sweep :: proc() {
	fmt.println("exponents")
	for first := -2300; first < 2300; first += 100 {
		h: [4]u64
		for e in first..<first+100 {
			h[0] = fold(h[0], key_f64(math.pow2_f64(e)), key_f32(math.pow2_f32(e)))
			h[1] = fold(h[1], key_f64(math.ldexp_f64(-1.9999999999999998, e)), key_f64(math.ldexp_f64(5e-324, e)))
			h[2] = fold(h[2], key_f64(math.ldexp_f64(1.7976931348623157e308, e)), key_f32(math.ldexp_f32(1.5000001, e)))
			h[3] = fold(h[3], key_f64(math.pow10_f64(f64(e)*0.5)), key_f32(math.pow10_f32(f32(e)*0.5)))
		}
		for x in h {
			fmt.printf("%016x ", x)
		}
		fmt.println()
	}
}

// `pow` with a result of any size, `pow` close to 1 with a large exponent, and `mod` with numbers far apart: other samples
// seldom get there.
far_sweep :: proc() {
	r := Random{88172645463325252}
	fmt.println("far apart")
	for _ in 0..<16 {
		h: [5]u64
		for _ in 0..<128 {
			w := words(inout r)
			x := abs(sized_f64(w, -1022, 1023))
			h[0] = fold(h[0], key_f64(math.pow_f64(x, (f64(w[2]>>40)/f64(1<<24)*2200-1100)/math.log2_f64(x))), 0)
			y := (f64(w[3]>>40)/f64(1<<24) - 0.5) * f64(u64(1)<<(w[2]%60))
			h[1] = fold(h[1], key_f64(math.pow_f64(ulps_f64(1, int(w[0]>>(12+w[1]%40))), y)), 0)
			h[2] = fold(h[2], key_f64(math.pow_f64(f64(int(w[0]%201)-100)*0.5, f64(int(w[1]%401)-200)*0.5)), 0)
			z := sized_f64(words(inout r), -1022, 1023)
			h[3] = fold(h[3], key_f64(math.mod_f64(x, z)), key_f64(math.remainder_f64(x, z)))
			h[4] = fold(h[4], key_f64(math.hypot_f64(x, z)), key_f64(math.atan2_f64(x, z)))
		}
		for x in h {
			fmt.printf("%016x ", x)
		}
		fmt.println()
	}
}

@(rodata)
EDGES_INT := [9]i64{min(i64), min(i64)+1, -128, -2, -1, 1, 2, 127, max(i64)}

// The smallest integer over -1 among them.
divide_edges :: proc() {
	fmt.println("divide")
	for i in 0..<len(EDGES_INT) {
		x := EDGES_INT[i]
		for j in 0..<len(EDGES_INT) {
			y := EDGES_INT[j]
			div, mod := math.divmod(x, y)
			fdiv, fmod := math.floor_divmod(x, y)
			fmt.println(x, y, div, mod, fdiv, fmod, math.floor_div(x, y), math.floor_mod(x, y), math.gcd(x, y), math.lcm(x, y))
			a, b := i8(x), i8(y)
			if b != 0 {
				fmt.println(a, b, math.floor_div(a, b), math.floor_mod(a, b), math.gcd(a, b), math.lcm(a, b))
			}
		}
		fmt.println(math.sign_i16(i16(x>>48)), math.sign_bit_i16(i16(x>>48)), math.sign_i32(i32(x>>32)), math.sign_bit_i32(i32(x>>32)))
	}
}

main :: proc() {
	fmt.println("vectors that failed:", all_vectors())
	unary_sweep_f64()
	unary_sweep_f32()
	binary_sweep_f64()
	binary_sweep_f32()
	other_sweep_f64()
	other_sweep_f32()
	reduce_sweep()
	integer_sweep()
	constants()
	exponent_sweep()
	far_sweep()
	divide_edges()
}
