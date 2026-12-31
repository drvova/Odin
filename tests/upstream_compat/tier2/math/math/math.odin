// Typical trignometric and other basic math routines.
package math

import "std:math"

Float_Class :: enum {
	Normal,    // an ordinary nonzero floating point value
	Subnormal, // a subnormal floating point value
	Zero,      // zero
	Neg_Zero,  // the negative zero
	NaN,       // Not-A-Number (NaN)
	Inf,       // positive infinity
	Neg_Inf,   // negative infinity
}

TAU :: 6.28318530717958647692528676655900576
PI  :: 3.14159265358979323846264338327950288

E :: 2.71828182845904523536

e :: E

SQRT_TWO   :: 1.41421356237309504880168872420969808
SQRT_THREE :: 1.73205080756887729352744634150587236
SQRT_FIVE  :: 2.23606797749978969640917366873127623

LN2  :: 0.693147180559945309417232121458176568
LN10 :: 2.30258509299404568401799145468436421

MAX_F64_PRECISION :: 16 // Maximum number of meaningful digits after the decimal point for 'f64'
MAX_F32_PRECISION :: 8  // Maximum number of meaningful digits after the decimal point for 'f32'
MAX_F16_PRECISION :: 4  // Maximum number of meaningful digits after the decimal point for 'f16'

RAD_PER_DEG :: TAU / 360.0
DEG_PER_RAD :: 360.0 / TAU

@(private, rodata)
pow10_pos_tab := [?]f32{
	1e00, 1e01, 1e02, 1e03, 1e04, 1e05, 1e06, 1e07, 1e08, 1e09,
	1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19,
	1e20, 1e21, 1e22, 1e23, 1e24, 1e25, 1e26, 1e27, 1e28, 1e29,
	1e30, 1e31, 1e32, 1e33, 1e34, 1e35, 1e36, 1e37, 1e38,
}

@(private, rodata)
pow10_neg_tab := [?]f32{
	1e-00, 1e-01, 1e-02, 1e-03, 1e-04, 1e-05, 1e-06, 1e-07, 1e-08, 1e-09,
	1e-10, 1e-11, 1e-12, 1e-13, 1e-14, 1e-15, 1e-16, 1e-17, 1e-18, 1e-19,
	1e-20, 1e-21, 1e-22, 1e-23, 1e-24, 1e-25, 1e-26, 1e-27, 1e-28, 1e-29,
	1e-30, 1e-31, 1e-32, 1e-33, 1e-34, 1e-35, 1e-36, 1e-37, 1e-38, 1e-39,
	1e-40, 1e-41, 1e-42, 1e-43, 1e-44, 1e-45,
}

pow10_f32 :: proc(n: f32) -> f32 {
	if trunc_f32(n) != n {
		return pow_f32(10, n)
	}
	if 0 <= n && n <= 38 {
		return pow10_pos_tab[uint(n)]
	}
	if -45 <= n && n <= 0 {
		return pow10_neg_tab[uint(-n)]
	}
	if n > 0 {
		return inf_f32(1)
	}
	return 0
}

@(private, rodata)
pow10_tab := [?]f64{
	1e-323, 1e-322, 1e-321, 1e-320, 1e-319, 1e-318, 1e-317, 1e-316, 1e-315, 1e-314,
	1e-313, 1e-312, 1e-311, 1e-310, 1e-309, 1e-308, 1e-307, 1e-306, 1e-305, 1e-304,
	1e-303, 1e-302, 1e-301, 1e-300, 1e-299, 1e-298, 1e-297, 1e-296, 1e-295, 1e-294,
	1e-293, 1e-292, 1e-291, 1e-290, 1e-289, 1e-288, 1e-287, 1e-286, 1e-285, 1e-284,
	1e-283, 1e-282, 1e-281, 1e-280, 1e-279, 1e-278, 1e-277, 1e-276, 1e-275, 1e-274,
	1e-273, 1e-272, 1e-271, 1e-270, 1e-269, 1e-268, 1e-267, 1e-266, 1e-265, 1e-264,
	1e-263, 1e-262, 1e-261, 1e-260, 1e-259, 1e-258, 1e-257, 1e-256, 1e-255, 1e-254,
	1e-253, 1e-252, 1e-251, 1e-250, 1e-249, 1e-248, 1e-247, 1e-246, 1e-245, 1e-244,
	1e-243, 1e-242, 1e-241, 1e-240, 1e-239, 1e-238, 1e-237, 1e-236, 1e-235, 1e-234,
	1e-233, 1e-232, 1e-231, 1e-230, 1e-229, 1e-228, 1e-227, 1e-226, 1e-225, 1e-224,
	1e-223, 1e-222, 1e-221, 1e-220, 1e-219, 1e-218, 1e-217, 1e-216, 1e-215, 1e-214,
	1e-213, 1e-212, 1e-211, 1e-210, 1e-209, 1e-208, 1e-207, 1e-206, 1e-205, 1e-204,
	1e-203, 1e-202, 1e-201, 1e-200, 1e-199, 1e-198, 1e-197, 1e-196, 1e-195, 1e-194,
	1e-193, 1e-192, 1e-191, 1e-190, 1e-189, 1e-188, 1e-187, 1e-186, 1e-185, 1e-184,
	1e-183, 1e-182, 1e-181, 1e-180, 1e-179, 1e-178, 1e-177, 1e-176, 1e-175, 1e-174,
	1e-173, 1e-172, 1e-171, 1e-170, 1e-169, 1e-168, 1e-167, 1e-166, 1e-165, 1e-164,
	1e-163, 1e-162, 1e-161, 1e-160, 1e-159, 1e-158, 1e-157, 1e-156, 1e-155, 1e-154,
	1e-153, 1e-152, 1e-151, 1e-150, 1e-149, 1e-148, 1e-147, 1e-146, 1e-145, 1e-144,
	1e-143, 1e-142, 1e-141, 1e-140, 1e-139, 1e-138, 1e-137, 1e-136, 1e-135, 1e-134,
	1e-133, 1e-132, 1e-131, 1e-130, 1e-129, 1e-128, 1e-127, 1e-126, 1e-125, 1e-124,
	1e-123, 1e-122, 1e-121, 1e-120, 1e-119, 1e-118, 1e-117, 1e-116, 1e-115, 1e-114,
	1e-113, 1e-112, 1e-111, 1e-110, 1e-109, 1e-108, 1e-107, 1e-106, 1e-105, 1e-104,
	1e-103, 1e-102, 1e-101, 1e-100, 1e-99, 1e-98, 1e-97, 1e-96, 1e-95, 1e-94,
	1e-93, 1e-92, 1e-91, 1e-90, 1e-89, 1e-88, 1e-87, 1e-86, 1e-85, 1e-84,
	1e-83, 1e-82, 1e-81, 1e-80, 1e-79, 1e-78, 1e-77, 1e-76, 1e-75, 1e-74,
	1e-73, 1e-72, 1e-71, 1e-70, 1e-69, 1e-68, 1e-67, 1e-66, 1e-65, 1e-64,
	1e-63, 1e-62, 1e-61, 1e-60, 1e-59, 1e-58, 1e-57, 1e-56, 1e-55, 1e-54,
	1e-53, 1e-52, 1e-51, 1e-50, 1e-49, 1e-48, 1e-47, 1e-46, 1e-45, 1e-44,
	1e-43, 1e-42, 1e-41, 1e-40, 1e-39, 1e-38, 1e-37, 1e-36, 1e-35, 1e-34,
	1e-33, 1e-32, 1e-31, 1e-30, 1e-29, 1e-28, 1e-27, 1e-26, 1e-25, 1e-24,
	1e-23, 1e-22, 1e-21, 1e-20, 1e-19, 1e-18, 1e-17, 1e-16, 1e-15, 1e-14,
	1e-13, 1e-12, 1e-11, 1e-10, 1e-09, 1e-08, 1e-07, 1e-06, 1e-05, 1e-04,
	1e-03, 1e-02, 1e-01, 1e00, 1e01, 1e02, 1e03, 1e04, 1e05, 1e06,
	1e07, 1e08, 1e09, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16,
	1e17, 1e18, 1e19, 1e20, 1e21, 1e22, 1e23, 1e24, 1e25, 1e26,
	1e27, 1e28, 1e29, 1e30, 1e31, 1e32, 1e33, 1e34, 1e35, 1e36,
	1e37, 1e38, 1e39, 1e40, 1e41, 1e42, 1e43, 1e44, 1e45, 1e46,
	1e47, 1e48, 1e49, 1e50, 1e51, 1e52, 1e53, 1e54, 1e55, 1e56,
	1e57, 1e58, 1e59, 1e60, 1e61, 1e62, 1e63, 1e64, 1e65, 1e66,
	1e67, 1e68, 1e69, 1e70, 1e71, 1e72, 1e73, 1e74, 1e75, 1e76,
	1e77, 1e78, 1e79, 1e80, 1e81, 1e82, 1e83, 1e84, 1e85, 1e86,
	1e87, 1e88, 1e89, 1e90, 1e91, 1e92, 1e93, 1e94, 1e95, 1e96,
	1e97, 1e98, 1e99, 1e100, 1e101, 1e102, 1e103, 1e104, 1e105, 1e106,
	1e107, 1e108, 1e109, 1e110, 1e111, 1e112, 1e113, 1e114, 1e115, 1e116,
	1e117, 1e118, 1e119, 1e120, 1e121, 1e122, 1e123, 1e124, 1e125, 1e126,
	1e127, 1e128, 1e129, 1e130, 1e131, 1e132, 1e133, 1e134, 1e135, 1e136,
	1e137, 1e138, 1e139, 1e140, 1e141, 1e142, 1e143, 1e144, 1e145, 1e146,
	1e147, 1e148, 1e149, 1e150, 1e151, 1e152, 1e153, 1e154, 1e155, 1e156,
	1e157, 1e158, 1e159, 1e160, 1e161, 1e162, 1e163, 1e164, 1e165, 1e166,
	1e167, 1e168, 1e169, 1e170, 1e171, 1e172, 1e173, 1e174, 1e175, 1e176,
	1e177, 1e178, 1e179, 1e180, 1e181, 1e182, 1e183, 1e184, 1e185, 1e186,
	1e187, 1e188, 1e189, 1e190, 1e191, 1e192, 1e193, 1e194, 1e195, 1e196,
	1e197, 1e198, 1e199, 1e200, 1e201, 1e202, 1e203, 1e204, 1e205, 1e206,
	1e207, 1e208, 1e209, 1e210, 1e211, 1e212, 1e213, 1e214, 1e215, 1e216,
	1e217, 1e218, 1e219, 1e220, 1e221, 1e222, 1e223, 1e224, 1e225, 1e226,
	1e227, 1e228, 1e229, 1e230, 1e231, 1e232, 1e233, 1e234, 1e235, 1e236,
	1e237, 1e238, 1e239, 1e240, 1e241, 1e242, 1e243, 1e244, 1e245, 1e246,
	1e247, 1e248, 1e249, 1e250, 1e251, 1e252, 1e253, 1e254, 1e255, 1e256,
	1e257, 1e258, 1e259, 1e260, 1e261, 1e262, 1e263, 1e264, 1e265, 1e266,
	1e267, 1e268, 1e269, 1e270, 1e271, 1e272, 1e273, 1e274, 1e275, 1e276,
	1e277, 1e278, 1e279, 1e280, 1e281, 1e282, 1e283, 1e284, 1e285, 1e286,
	1e287, 1e288, 1e289, 1e290, 1e291, 1e292, 1e293, 1e294, 1e295, 1e296,
	1e297, 1e298, 1e299, 1e300, 1e301, 1e302, 1e303, 1e304, 1e305, 1e306,
	1e307, 1e308,
}

pow10_f64 :: proc(n: f64) -> f64 {
	if trunc_f64(n) != n {
		return pow_f64(10, n)
	}
	if -323 <= n && n <= 308 {
		return pow10_tab[int(n)+323]
	}

	if n > 0 {
		return inf_f64(1)
	}
	return 0
}

pow2_f64 :: proc(exp: int) -> (res: f64) {
	switch {
	case exp >= -1022 && exp <= 1023: // Normal
		return math.f64_from_bits(u64(exp+F64_BIAS) << F64_SHIFT)
	case exp < -1075: // Underflow
		return f64(0)
	case exp == -1075: // Underflow.
		// Note that pow(2, -1075) returns 0h1 on Windows and 0h0 on macOS & Linux.
		return 0h00000000_00000000
	case exp < -1022: // Denormal
		x := u64(exp+(F64_SHIFT+1)+F64_BIAS) << F64_SHIFT
		return f64(1) / (1 << (F64_SHIFT + 1)) * math.f64_from_bits(x)
	}
	// exp > 1023: Overflow, +Inf
	return 0h7ff00000_00000000
}

pow2_f32 :: proc(exp: int) -> (res: f32) {
	switch {
	case exp >= -126 && exp <= 127: // Normal
		return math.f32_from_bits(u32(exp+F32_BIAS) << F32_SHIFT)
	case exp < -151: // Underflow
		return f32(0)
	case exp < -126: // Denormal
		x := u32(exp+(F32_SHIFT+1)+F32_BIAS) << F32_SHIFT
		return f32(1) / (1 << (F32_SHIFT + 1)) * math.f32_from_bits(x)
	}
	// exp > 127: Overflow, +Inf
	return 0h7f80_0000
}

// ldexp is the inverse of frexp
// it returns val * 2**exp.
//
// Special cases:
// 	ldexp(+0,   exp) = +0
// 	ldexp(-0,   exp) = -0
// 	ldexp(+inf, exp) = +inf
// 	ldexp(-inf, exp) = -inf
// 	ldexp(NaN,  exp) = NaN
ldexp_f64 :: proc(val: f64, exp: int) -> f64 {
	mask  :: F64_MASK
	shift :: F64_SHIFT
	bias  :: F64_BIAS

	switch {
	case val == 0:
		return val
	case is_inf_f64(val) || is_nan_f64(val):
		return val
	}
	exp := exp
	exp = clamp(exp, -(2*F64_MAX_EXP + F64_MANT_DIG), 2*F64_MAX_EXP+F64_MANT_DIG)
	frac, e := normalize_f64(val)
	exp += e
	x := math.f64_bits(frac)
	exp += int(x>>shift)&mask - bias
	if exp < -1075 { // underflow
		return copy_sign_f64(0, frac)
	} else if exp > 1023 { // overflow
		if frac < 0 {
			return inf_f64(-1)
		}
		return inf_f64(+1)
	}

	m: f64 = 1
	if exp < -1022 { // denormal
		exp += 53
		m = 1.0 / (1 << 53)
	}
	x &~= mask << shift
	x |= u64(exp+bias) << shift
	return m * math.f64_from_bits(x)
}
ldexp_f32 :: proc(val: f32, exp: int) -> f32 { return f32(ldexp_f64(f64(val), exp)) }

log_f32 :: proc(x, base: f32) -> f32 { return f32(log_f64(f64(x), f64(base))) }

log_f64 :: proc(x, base: f64) -> f64 {
	switch base {
	case 2:  return log2_f64(x)
	case 10: return log10_f64(x)
	}
	return ln_f64(x) / ln_f64(base)
}

log2_f32 :: proc(x: f32) -> f32 { return f32(log2_f64(f64(x))) }

log2_f64 :: proc(x: f64) -> f64 {
	frac, exp := frexp_f64(x)
	if frac == 0.5 {
		return f64(exp - 1)
	}
	if frac < SQRT_TWO/2 {
		frac *= 2
		exp -= 1
	}
	return f64(exp) + ln_f64(frac)*(1/LN2)
}

log10_f32 :: proc(x: f32) -> f32 { return f32(log10_f64(f64(x))) }

log10_f64 :: proc(x: f64) -> f64 {
	LOG10_2_HI :: 0.30102999566383914
	LOG10_2_LO :: 1.42050232272661e-13
	// 1/LN10, rounded once as upstream does. Safe Odin rounds LN10 before it divides, which is one ulp less.
	INV_LN10 :: 0h3fdb_cb7b_1526_e50e

	frac, exp := frexp_f64(x)
	if frac < SQRT_TWO/2 {
		frac *= 2
		exp -= 1
	}
	e := f64(exp)
	r := e*LOG10_2_HI + (e*LOG10_2_LO + ln_f64(frac)*INV_LN10)
	n := round_f64(r)
	if r != n && abs(r-n) <= 4*F64_EPSILON*abs(n) && pow10_f64(n) == x {
		return n
	}
	return r
}

tan_f32 :: proc(theta: f32) -> f32 { return f32(tan_f64(f64(theta))) }

// Return the tangent of θ in radians.
tan_f64 :: proc(theta: f64) -> f64 { return sin_f64(theta) / cos_f64(theta) }

lerp     :: proc(a, b: $T, t: $E) -> (x: T) { return a*(1-t) + b*t }
saturate :: proc(a: $T) -> (x: T) { return clamp(a, 0, 1) }

unlerp :: proc(a, b, x: $T) -> (t: T) {
	return (x - a) / (b - a)
}

remap :: proc(old_value, old_min, old_max, new_min, new_max: $T) -> (x: T) {
	old_range := old_max - old_min
	new_range := new_max - new_min
	if old_range == 0 {
		return new_min + new_range/2
	}
	return ((old_value-old_min)/old_range)*new_range + new_min
}

// `remap` for integers. Upstream takes the same way in i64, u64 or u128, whichever is wide enough; this one keeps the
// magnitudes of the three spans in a u64 each and their signs apart, so every result is exact there as well.
remap_integer :: proc(old_value, old_min, old_max, new_min, new_max: $T) -> (x: T) {
	a := u64(old_value)-u64(old_min) if old_value >= old_min else u64(old_min)-u64(old_value)
	b := u64(new_max)-u64(new_min) if new_max >= new_min else u64(new_min)-u64(new_max)
	c := u64(old_max)-u64(old_min) if old_max >= old_min else u64(old_min)-u64(old_max)
	if c == 0 {
		return T(u64(new_min)+b/2) if new_max >= new_min else T(u64(new_min)-b/2)
	}
	hi, lo := _mul_u64(a, b)
	q := _div_u128_u64(hi, lo, c)
	if ((old_value < old_min) != (new_max < new_min)) != (old_max < old_min) {
		q = 0 - q
	}
	return T(q + u64(new_min))
}

remap_clamped :: proc(old_value, old_min, old_max, new_min, new_max: $T) -> (x: T) {
	remapped := remap(old_value, old_min, old_max, new_min, new_max)
	return clamp(remapped, min(new_min, new_max), max(new_min, new_max))
}

// `remap_clamped` for integers.
remap_clamped_integer :: proc(old_value, old_min, old_max, new_min, new_max: $T) -> (x: T) {
	value := clamp(old_value, min(old_min, old_max), max(old_min, old_max))
	remapped := remap_integer(value, old_min, old_max, new_min, new_max)
	return clamp(remapped, min(new_min, new_max), max(new_min, new_max))
}

wrap :: proc(x, y: $T) -> T {
	tmp := T(mod_f64(f64(x), f64(y)))
	if tmp < 0 {
		tmp += y
	}
	return 0 if tmp == y else tmp
}
angle_diff :: proc(a, b: $T) -> T {
	dist := wrap(b-a, T(TAU))
	return wrap(dist*2, T(TAU)) - dist
}

angle_lerp :: proc(a, b, t: $T) -> T {
	return a + angle_diff(a, b)*t
}

step :: proc(edge, x: $T) -> T {
	return 0 if x < edge else 1
}

smoothstep :: proc(edge0, edge1, x: $T) -> T {
	t := clamp((x-edge0)/(edge1-edge0), 0, 1)
	return t * t * (3 - 2*t)
}

bias :: proc(t, b: $T) -> T {
	return t / (((1/b)-2)*(1-t) + 1)
}
gain :: proc(t, g: $T) -> T {
	if t < 0.5 {
		return bias(t*2, g) * 0.5
	}
	return bias(t*2-1, 1-g)*0.5 + 0.5
}

sign_f32 :: proc(x: f32) -> f32 { return x if is_nan_f32(x) else f32(int(0 < x)-int(x < 0)) }
sign_f64 :: proc(x: f64) -> f64 { return x if is_nan_f64(x) else f64(int(0 < x)-int(x < 0)) }
sign_int :: proc(x: int) -> int { return int(0 < x) - int(x < 0) }
sign_i16 :: proc(x: i16) -> i16 { return i16(int(0 < x) - int(x < 0)) }
sign_i32 :: proc(x: i32) -> i32 { return i32(int(0 < x) - int(x < 0)) }
sign_i64 :: proc(x: i64) -> i64 { return i64(int(0 < x) - int(x < 0)) }

sign_bit_f32 :: proc(x: f32) -> bool { return math.f32_bits(x)&(1<<31) != 0 }
sign_bit_f64 :: proc(x: f64) -> bool { return math.f64_bits(x)&(1<<63) != 0 }
sign_bit_int :: proc(x: int) -> bool { return uint(x)&(1<<63) != 0 }
sign_bit_i16 :: proc(x: i16) -> bool { return u16(x)&(1<<15) != 0 }
sign_bit_i32 :: proc(x: i32) -> bool { return u32(x)&(1<<31) != 0 }
sign_bit_i64 :: proc(x: i64) -> bool { return u64(x)&(1<<63) != 0 }

copy_sign_f32 :: proc(x, y: f32) -> f32 {
	ix := math.f32_bits(x)
	iy := math.f32_bits(y)
	ix &= 0x7fff_ffff
	ix |= iy & 0x8000_0000
	return math.f32_from_bits(ix)
}
copy_sign_f64 :: proc(x, y: f64) -> f64 {
	ix := math.f64_bits(x)
	iy := math.f64_bits(y)
	ix &= 0x7fff_ffff_ffff_ffff
	ix |= iy & 0x8000_0000_0000_0000
	return math.f64_from_bits(ix)
}

to_radians_f32 :: proc(degrees: f32) -> f32 { return degrees * RAD_PER_DEG }
to_radians_f64 :: proc(degrees: f64) -> f64 { return degrees * RAD_PER_DEG }
to_degrees_f32 :: proc(radians: f32) -> f32 { return radians * DEG_PER_RAD }
to_degrees_f64 :: proc(radians: f64) -> f64 { return radians * DEG_PER_RAD }

trunc_f32 :: proc(x: f32) -> f32 {
	trunc_internal :: proc(f: f32) -> f32 {
		mask  :: F32_MASK
		shift :: F32_SHIFT
		bias  :: F32_BIAS

		if f < 1 {
			switch {
			case f < 0:  return -trunc_internal(-f)
			case f == 0: return f
			case:        return 0
			}
		}

		x := math.f32_bits(f)
		e := (x>>shift)&mask - bias

		if e < shift {
			x &~= 1<<(shift-e) - 1
		}
		return math.f32_from_bits(x)
	}
	switch classify_f32(x) {
	case .Zero, .Neg_Zero, .NaN, .Inf, .Neg_Inf:
		return x
	case .Normal, .Subnormal: // carry on
	}
	return trunc_internal(x)
}

// Removes the fractional part of the value, i.e. rounds towards zero.
trunc_f64 :: proc(x: f64) -> f64 {
	trunc_internal :: proc(f: f64) -> f64 {
		mask  :: F64_MASK
		shift :: F64_SHIFT
		bias  :: F64_BIAS

		if f < 1 {
			switch {
			case f < 0:  return -trunc_internal(-f)
			case f == 0: return f
			case:        return 0
			}
		}

		x := math.f64_bits(f)
		e := (x>>shift)&mask - bias

		if e < shift {
			x &~= 1<<(shift-e) - 1
		}
		return math.f64_from_bits(x)
	}
	switch classify_f64(x) {
	case .Zero, .Neg_Zero, .NaN, .Inf, .Neg_Inf:
		return x
	case .Normal, .Subnormal: // carry on
	}
	return trunc_internal(x)
}

round_f32 :: proc(x: f32) -> f32 {
	// origin: Go /src/math/floor.go
	//
	// Copyright (c) 2009 The Go Authors. All rights reserved.
	//
	// Redistribution and use in source and binary forms, with or without
	// modification, are permitted provided that the following conditions are
	// met:
	//
	//    * Redistributions of source code must retain the above copyright
	// notice, this list of conditions and the following disclaimer.
	//    * Redistributions in binary form must reproduce the above
	// copyright notice, this list of conditions and the following disclaimer
	// in the documentation and/or other materials provided with the
	// distribution.
	//    * Neither the name of Google Inc. nor the names of its
	// contributors may be used to endorse or promote products derived from
	// this software without specific prior written permission.
	//
	// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
	// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
	// LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
	// A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
	// OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
	// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
	// LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
	// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
	// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
	// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
	// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

	mask  :: F32_MASK
	shift :: F32_SHIFT
	bias  :: F32_BIAS

	bits := math.f32_bits(x)
	e := (bits >> shift) & mask

	if e < bias {
		bits &= 0x8000_0000
		if e == bias-1 {
			bits |= math.f32_bits(f32(1))
		}
	} else if e < bias+shift {
		half     :: 1 << (shift - 1)
		mantissa :: (1 << shift) - 1
		e -= bias
		bits += half >> e
		bits &~= mantissa >> e
	}

	return math.f32_from_bits(bits)
}

round_f64 :: proc(x: f64) -> f64 {
	// origin: Go /src/math/floor.go
	//
	// Copyright (c) 2009 The Go Authors. All rights reserved.
	//
	// Redistribution and use in source and binary forms, with or without
	// modification, are permitted provided that the following conditions are
	// met:
	//
	//    * Redistributions of source code must retain the above copyright
	// notice, this list of conditions and the following disclaimer.
	//    * Redistributions in binary form must reproduce the above
	// copyright notice, this list of conditions and the following disclaimer
	// in the documentation and/or other materials provided with the
	// distribution.
	//    * Neither the name of Google Inc. nor the names of its
	// contributors may be used to endorse or promote products derived from
	// this software without specific prior written permission.
	//
	// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
	// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
	// LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
	// A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
	// OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
	// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
	// LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
	// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
	// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
	// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
	// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

	mask  :: F64_MASK
	shift :: F64_SHIFT
	bias  :: F64_BIAS

	bits := math.f64_bits(x)
	e := (bits >> shift) & mask

	if e < bias {
		bits &= 0x8000_0000_0000_0000
		if e == bias-1 {
			bits |= math.f64_bits(f64(1))
		}
	} else if e < bias+shift {
		half     :: 1 << (shift - 1)
		mantissa :: (1 << shift) - 1
		e -= bias
		bits += half >> e
		bits &~= mantissa >> e
	}

	return math.f64_from_bits(bits)
}

ceil_f32 :: proc(x: f32) -> f32 { return -floor_f32(-x) }

ceil_f64 :: proc(x: f64) -> f64 { return -floor_f64(-x) }

floor_f32 :: proc(x: f32) -> f32 {
	if x == 0 || is_nan_f32(x) || is_inf_f32(x) {
		return x
	}
	if x < 0 {
		d, fract := modf_f32(-x)
		if fract != 0.0 {
			d = d + 1
		}
		return -d
	}
	d, _ := modf_f32(x)
	return d
}
floor_f64 :: proc(x: f64) -> f64 {
	if x == 0 || is_nan_f64(x) || is_inf_f64(x) {
		return x
	}
	if x < 0 {
		d, fract := modf_f64(-x)
		if fract != 0.0 {
			d = d + 1
		}
		return -d
	}
	d, _ := modf_f64(x)
	return d
}

// Upstream's `/` and `%` give `min` and 0 for the smallest integer over -1, where Safe Odin panics.
@(private)
_quotient :: proc(x, y: $T) -> T {
	return 0-x if y < 0 && y+1 == 0 else x/y
}
@(private)
_remainder :: proc(x, y: $T) -> T {
	return 0 if y < 0 && y+1 == 0 else x%y
}

floor_div :: proc(x, y: $T) -> T {
	a := _quotient(x, y)
	r := _remainder(x, y)
	if (r > 0 && y < 0) || (r < 0 && y > 0) {
		a -= 1
	}
	return a
}

floor_mod :: proc(x, y: $T) -> T {
	r := _remainder(x, y)
	if (r > 0 && y < 0) || (r < 0 && y > 0) {
		r += y
	}
	return r
}

divmod :: proc(x, y: $T) -> (div, mod: T) {
	div = _quotient(x, y)
	mod = _remainder(x, y)
	return
}

floor_divmod :: proc(x, y: $T) -> (div, mod: T) {
	div = _quotient(x, y)
	mod = _remainder(x, y)
	if (mod > 0 && y < 0) || (mod < 0 && y > 0) {
		div -= 1
		mod += y
	}
	return
}

modf_f32 :: proc(x: f32) -> (int: f32, frac: f32) {
	shift :: F32_SHIFT
	mask  :: F32_MASK
	bias  :: F32_BIAS

	if x < 1 {
		switch {
		case x < 0:
			int, frac = modf_f32(-x)
			return -int, -frac
		case x == 0:
			return x, x
		}
		return 0, x
	}
	if is_inf_f32(x) {
		return x, 0
	}

	i := math.f32_bits(x)
	e := uint(i>>shift)&mask - bias

	if e < shift {
		i &~= 1<<(shift-e) - 1
	}
	int = math.f32_from_bits(i)
	frac = x - int
	return
}
modf_f64 :: proc(x: f64) -> (int: f64, frac: f64) {
	shift :: F64_SHIFT
	mask  :: F64_MASK
	bias  :: F64_BIAS

	if x < 1 {
		switch {
		case x < 0:
			int, frac = modf_f64(-x)
			return -int, -frac
		case x == 0:
			return x, x
		}
		return 0, x
	}
	if is_inf_f64(x) {
		return x, 0
	}

	i := math.f64_bits(x)
	e := uint(i>>shift)&mask - bias

	if e < shift {
		i &~= 1<<(shift-e) - 1
	}
	int = math.f64_from_bits(i)
	frac = x - int
	return
}

mod_f32 :: proc(x, y: f32) -> (n: f32) {
	return f32(mod_f64(f64(x), f64(y)))
}
mod_f64 :: proc(x, y: f64) -> (n: f64) {
	switch {
	case is_nan_f64(x) || is_nan_f64(y) || is_inf_f64(x) || y == 0:
		return nan_f64()
	case is_inf_f64(y) || abs(x) < abs(y):
		return x
	}
	ux, uy := math.f64_bits(abs(x)), math.f64_bits(abs(y))
	ex, ey := int(ux>>F64_SHIFT), int(uy>>F64_SHIFT)
	mx, my := ux&(1<<F64_SHIFT-1), uy&(1<<F64_SHIFT-1)
	if ex == 0 {
		ex = 1
	} else {
		mx |= 1 << F64_SHIFT
	}
	if ey == 0 {
		ey = 1
	} else {
		my |= 1 << F64_SHIFT
	}
	for ex > ey {
		step := min(ex-ey, 63-F64_SHIFT)
		mx = (mx << uint(step)) % my
		ex -= step
	}
	mx %= my
	return copy_sign_f64(ldexp_f64(f64(mx), ey-F64_BIAS-F64_SHIFT), x)
}

remainder_f32 :: proc(x, y: f32) -> f32 { return f32(remainder_f64(f64(x), f64(y))) }
remainder_f64 :: proc(x, y: f64) -> f64 {
	switch {
	case is_nan_f64(x) || is_nan_f64(y) || is_inf_f64(x) || y == 0:
		return nan_f64()
	case is_inf_f64(y):
		return x
	}
	ay := abs(y)
	r := abs(x)
	if ay <= F64_MAX/2 {
		r = mod_f64(r, 2*ay)
	}
	odd := false
	if r >= ay {
		r -= ay
		odd = true
	}
	if r > ay-r || (r == ay-r && odd) {
		r -= ay
	}
	return -r if sign_bit_f64(x) else r
}

gcd :: proc(x, y: $T) -> T {
	x, y := x, y
	for y != 0 {
		x = _remainder(x, y)
		x, y = y, x
	}
	return abs(x)
}

lcm :: proc(x, y: $T) -> T {
	if x == 0 || y == 0 {
		return 0
	}
	return abs(x / gcd(x, y) * y)
}

normalize_f32 :: proc(x: f32) -> (y: f32, exponent: int) {
	if abs(x) < F32_MIN {
		return x*(1<<F32_SHIFT), -F32_SHIFT
	}
	return x, 0
}
normalize_f64 :: proc(x: f64) -> (y: f64, exponent: int) {
	if abs(x) < F64_MIN {
		return x*(1<<F64_SHIFT), -F64_SHIFT
	}
	return x, 0
}

frexp_f32 :: proc(x: f32) -> (significand: f32, exponent: int) {
	f, e := frexp_f64(f64(x))
	return f32(f), e
}
// frexp breaks the value into a normalized fraction, and an integral power of two
// It returns a significand and exponent satisfying x == significand * 2**exponent
// with the absolute value of significand in the intervalue of [0.5, 1).
//
// Special cases:
// 	frexp(+0)   = +0,   0
// 	frexp(-0)   = -0,   0
// 	frexp(+inf) = +inf, 0
// 	frexp(-inf) = -inf, 0
// 	frexp(NaN)  = NaN,  0
frexp_f64 :: proc(f: f64) -> (significand: f64, exponent: int) {
	mask  :: F64_MASK
	shift :: F64_SHIFT
	bias  :: F64_BIAS

	switch {
	case f == 0:
		return f, 0
	case is_inf_f64(f) || is_nan_f64(f):
		return f, 0
	}
	f := f

	f, exponent = normalize_f64(f)
	x := math.f64_bits(f)
	exponent += int((x>>shift)&mask) - bias + 1
	x &~= mask << shift
	x |= (-1 + bias) << shift
	significand = math.f64_from_bits(x)
	return
}

binomial :: proc(n, k: int) -> int {
	switch {
	case k < 0 || k > n: return 0
	case k == 0:         return 1
	case 2*k > n:        return binomial(n, n-k)
	}

	b := n
	for i in 2..=k {
		g := gcd(b, i)
		b = (b / g) * ((n + 1 - i) / (i / g))
	}
	return b
}

@(private, rodata)
factorial_table := [21]int{
	1,
	1,
	2,
	6,
	24,
	120,
	720,
	5_040,
	40_320,
	362_880,
	3_628_800,
	39_916_800,
	479_001_600,
	6_227_020_800,
	87_178_291_200,
	1_307_674_368_000,
	20_922_789_888_000,
	355_687_428_096_000,
	6_402_373_705_728_000,
	121_645_100_408_832_000,
	2_432_902_008_176_640_000,
}

factorial :: proc(n: int) -> int {
	return factorial_table[n]
}

classify_f32 :: proc(x: f32) -> Float_Class {
	switch {
	case x == 0:
		i := i32(math.f32_bits(x))
		if i < 0 {
			return .Neg_Zero
		}
		return .Zero
	case x*0.5 == x:
		if x < 0 {
			return .Neg_Inf
		}
		return .Inf
	case !(x == x):
		return .NaN
	}

	u := math.f32_bits(x)
	exp := int(u>>23) & (1<<8 - 1)
	if exp == 0 {
		return .Subnormal
	}
	return .Normal
}
// Returns the `Float_Class` of the value, i.e. whether normal, subnormal, zero, negative zero, NaN, infinity or
// negative infinity.
classify_f64 :: proc(x: f64) -> Float_Class {
	switch {
	case x == 0:
		i := i64(math.f64_bits(x))
		if i < 0 {
			return .Neg_Zero
		}
		return .Zero
	case x*0.5 == x:
		if x < 0 {
			return .Neg_Inf
		}
		return .Inf
	case !(x == x):
		return .NaN
	}
	u := math.f64_bits(x)
	exp := int(u>>52) & (1<<11 - 1)
	if exp == 0 {
		return .Subnormal
	}
	return .Normal
}

is_nan_f32 :: proc(x: f32) -> bool { return classify_f32(x) == .NaN }
is_nan_f64 :: proc(x: f64) -> bool { return classify_f64(x) == .NaN }

// is_inf reports whether f is an infinity, according to sign.
// If sign > 0, is_inf reports whether f is positive infinity.
// If sign < 0, is_inf reports whether f is negative infinity.
// If sign == 0, is_inf reports whether f is either infinity.
is_inf_f32 :: proc(x: f32, sign: int = 0) -> bool {
	class := classify_f32(x)
	switch {
	case sign > 0:
		return class == .Inf
	case sign < 0:
		return class == .Neg_Inf
	}
	return class == .Inf || class == .Neg_Inf
}

is_inf_f64 :: proc(x: f64, sign: int = 0) -> bool {
	class := classify_f64(x)
	switch {
	case sign > 0:
		return class == .Inf
	case sign < 0:
		return class == .Neg_Inf
	}
	return class == .Inf || class == .Neg_Inf
}

inf_f32 :: proc(sign: int) -> f32 {
	return f32(inf_f64(sign))
}
inf_f64 :: proc(sign: int) -> f64 {
	if sign >= 0 {
		return 0h7ff00000_00000000
	} else {
		return 0hfff00000_00000000
	}
}

nan_f32 :: proc() -> f32 {
	return f32(nan_f64())
}
nan_f64 :: proc() -> f64 {
	return math.f64_from_bits(0x7ff80000_00000001)
}

is_power_of_two :: proc(x: int) -> bool {
	return x > 0 && (x&(x-1)) == 0
}

next_power_of_two :: proc(x: int) -> int {
	if x <= 1 {
		return 1
	}
	n := 64 - _count_leading_zeros_u64(u64(x)-1)
	return int(1) << n
}

sum :: proc(x: $T/[]$E) -> (res: E) {
	for i in x {
		res += i
	}
	return
}

prod :: proc(x: $T/[]$E) -> (res: E) {
	res = 1
	for i in x {
		res *= i
	}
	return
}

cumsum_inplace :: proc(inout x: []$E) {
	for i in 1..<len(x) {
		x[i] = x[i-1] + x[i]
	}
}

cumsum :: proc(inout dst: []$E, src: []E) -> int {
	N := min(len(dst), len(src))
	if N > 0 {
		dst[0] = src[0]
		for i in 1..<N {
			dst[i] = dst[i-1] + src[i]
		}
	}
	return N
}

atan2_f32 :: proc(y, x: f32) -> f32 {
	// TODO(bill): Better atan2_f32
	return f32(atan2_f64(f64(y), f64(x)))
}

/*
 Return the arc tangent of y/x in radians. Defined on the domain [-∞, ∞] for x and y with a range of [-π, π]

 Special cases:
	atan2(y, NaN)     = NaN
	atan2(NaN, x)     = NaN
	atan2(+0, x>=0)   = + 0
	atan2(-0, x>=0)   = - 0
	atan2(+0, x<=-0)  = + π
	atan2(-0, x<=-0)  = - π
	atan2(y>0, 0)     = + π/2
	atan2(y<0, 0)     = - π/2
	atan2(+∞, +∞)     = + π/4
	atan2(-∞, +∞)     = - π/4
	atan2(+∞, -∞)     =   3π/4
	atan2(-∞, -∞)     = - 3π/4
	atan2(y, +∞)      =   0
	atan2(y>0, -∞)    = + π
	atan2(y<0, -∞)    = - π
	atan2(+∞, x)      = + π/2
	atan2(-∞, x)      = - π/2
*/
atan2_f64 :: proc(y, x: f64) -> f64 {
	// TODO(bill): Faster atan2_f64 if possible

	// The original C code:
	//   Stephen L. Moshier
	//   moshier@na-net.ornl.gov

	NAN := math.f64_from_bits(0x7fff_ffff_ffff_ffff)
	INF :: 0h7FF0_0000_0000_0000
	PI  :: 0h4009_21fb_5444_2d18

	atan :: proc(x: f64) -> f64 {
		if x == 0 {
			return x
		}
		if x > 0 {
			return s_atan(x)
		}
		return -s_atan(-x)
	}
	// s_atan reduces its argument (known to be positive) to the range [0, 0.66] and calls x_atan.
	s_atan :: proc(x: f64) -> f64 {
		MORE_BITS :: 6.123233995736765886130e-17 // pi/2 = PIO2 + MORE_BITS
		TAN3PI08  :: 2.41421356237309504880      // tan(3*pi/8)
		if x <= 0.66 {
			return x_atan(x)
		}
		if x > TAN3PI08 {
			return PI/2 - x_atan(1/x) + MORE_BITS
		}
		return PI/4 + x_atan((x-1)/(x+1)) + 0.5*MORE_BITS
	}
	// x_atan evaluates a series valid in the range [0, 0.66].
	x_atan :: proc(x: f64) -> f64 {
		P0 :: -8.750608600031904122785e-01
		P1 :: -1.615753718733365076637e+01
		P2 :: -7.500855792314704667340e+01
		P3 :: -1.228866684490136173410e+02
		P4 :: -6.485021904942025371773e+01
		Q0 :: +2.485846490142306297962e+01
		Q1 :: +1.650270098316988542046e+02
		Q2 :: +4.328810604912902668951e+02
		Q3 :: +4.853903996359136964868e+02
		Q4 :: +1.945506571482613964425e+02

		z := x * x
		z = z * ((((P0*z+P1)*z+P2)*z+P3)*z + P4) / (((((z+Q0)*z+Q1)*z+Q2)*z+Q3)*z + Q4)
		z = x*z + x
		return z
	}

	switch {
	case is_nan_f64(y) || is_nan_f64(x):
		return NAN
	case y == 0:
		if x >= 0 && !sign_bit_f64(x) {
			return copy_sign_f64(0.0, y)
		}
		return copy_sign_f64(PI, y)
	case x == 0:
		return copy_sign_f64(PI/2, y)
	case is_inf_f64(x, 0):
		if is_inf_f64(x, 1) {
			if is_inf_f64(y, 0) {
				return copy_sign_f64(PI/4, y)
			}
			return copy_sign_f64(0, y)
		}
		if is_inf_f64(y, 0) {
			return copy_sign_f64(3*PI/4, y)
		}
		return copy_sign_f64(PI, y)
	case is_inf_f64(y, 0):
		return copy_sign_f64(PI/2, y)
	}

	q := atan(y / x)
	if x < 0 {
		if y > 0 {
			return q + PI
		}
		return q - PI
	}
	return q
}

// Return the arc tangent of x, in radians. Defined on the domain of [-∞, ∞] with a range of [-π/2, π/2]
atan :: proc(x: $T) -> T {
	return T(atan2_f64(f64(x), 1))
}

// Return the arc sine of x, in radians. Defined on the domain of [-1, 1] with a range of [-π/2, π/2]
asin_f64 :: proc(x: f64) -> f64 {
	/* origin: FreeBSD /usr/src/lib/msun/src/e_asin.c */
	/*
	 * ====================================================
	 * Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
	 *
	 * Developed at SunSoft, a Sun Microsystems, Inc. business.
	 * Permission to use, copy, modify, and distribute this
	 * software is freely granted, provided that this notice
	 * is preserved.
	 * ====================================================
	 */

	pio2_hi :: 0h3FF921FB54442D18
	pio2_lo :: 0h3C91A62633145C07
	pS0     :: 0h3FC5555555555555
	pS1     :: 0hBFD4D61203EB6F7D
	pS2     :: 0h3FC9C1550E884455
	pS3     :: 0hBFA48228B5688F3B
	pS4     :: 0h3F49EFE07501B288
	pS5     :: 0h3F023DE10DFDF709
	qS1     :: 0hC0033A271C8A2D4B
	qS2     :: 0h40002AE59C598AC8
	qS3     :: 0hBFE6066C1B8D0159
	qS4     :: 0h3FB3B8C5B12E9282

	R :: proc(z: f64) -> f64 {
		p, q: f64
		p = z * (pS0 + z*(pS1+z*(pS2+z*(pS3+z*(pS4+z*pS5)))))
		q = 1.0 + z*(qS1+z*(qS2+z*(qS3+z*qS4)))
		return p / q
	}

	x := x
	z, r, s: f64
	dwords := math.f64_bits(x)
	hx := u32(dwords >> 32)
	ix := hx & 0x7fffffff
	/* |x| >= 1 or nan */
	if ix >= 0x3ff00000 {
		lx := u32(dwords)
		if (ix - 0x3ff00000 | lx) == 0 {
			/* asin(1) = +-pi/2 with inexact */
			return x*pio2_hi + 1e-120
		}
		return 0 / (x - x)
	}
	/* |x| < 0.5 */
	if ix < 0x3fe00000 {
		/* if 0x1p-1022 <= |x| < 0x1p-26, avoid raising underflow */
		if ix < 0x3e500000 && ix >= 0x00100000 {
			return x
		}
		return x + x*R(x*x)
	}
	/* 1 > |x| >= 0.5 */
	z = (1 - abs(x)) * 0.5
	s = sqrt_f64(z)
	r = R(z)
	if ix >= 0x3fef3333 { /* if |x| > 0.975 */
		x = pio2_hi - (2*(s+s*r) - pio2_lo)
	} else {
		f, c: f64
		/* f+c = sqrt(z) */
		f = s
		f = math.f64_from_bits(math.f64_bits(f) & 0xffffffff_00000000)
		c = (z - f*f) / (s + f)
		x = 0.5*pio2_hi - (2*s*r - (pio2_lo - 2*c) - (0.5*pio2_hi - 2*f))
	}
	return -x if hx>>31 != 0 else x
}
asin_f32 :: proc(x: f32) -> f32 {
	return f32(asin_f64(f64(x)))
}

// Return the arc cosine of x, in radians. Defined on the domain of [-1, 1] with a range of [0, π].
acos_f64 :: proc(x: f64) -> f64 {
	/* origin: FreeBSD /usr/src/lib/msun/src/e_acos.c */
	/*
	 * ====================================================
	 * Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
	 *
	 * Developed at SunSoft, a Sun Microsystems, Inc. business.
	 * Permission to use, copy, modify, and distribute this
	 * software is freely granted, provided that this notice
	 * is preserved.
	 * ====================================================
	 */

	pio2_hi :: 0h3FF921FB54442D18
	pio2_lo :: 0h3C91A62633145C07
	pS0     :: 0h3FC5555555555555
	pS1     :: 0hBFD4D61203EB6F7D
	pS2     :: 0h3FC9C1550E884455
	pS3     :: 0hBFA48228B5688F3B
	pS4     :: 0h3F49EFE07501B288
	pS5     :: 0h3F023DE10DFDF709
	qS1     :: 0hC0033A271C8A2D4B
	qS2     :: 0h40002AE59C598AC8
	qS3     :: 0hBFE6066C1B8D0159
	qS4     :: 0h3FB3B8C5B12E9282

	R :: proc(z: f64) -> f64 {
		p, q: f64
		p = z * (pS0 + z*(pS1+z*(pS2+z*(pS3+z*(pS4+z*pS5)))))
		q = 1.0 + z*(qS1+z*(qS2+z*(qS3+z*qS4)))
		return p / q
	}

	z, w, s, c, df: f64
	dwords := math.f64_bits(x)
	hx := u32(dwords >> 32)
	ix := hx & 0x7fffffff
	/* |x| >= 1 or nan */
	if ix >= 0x3ff00000 {
		lx := u32(dwords)

		if (ix - 0x3ff00000 | lx) == 0 {
			/* acos(1)=0, acos(-1)=pi */
			if hx>>31 != 0 {
				return 2*pio2_hi + 1e-120
			}
			return 0
		}
		return 0 / (x - x)
	}
	/* |x| < 0.5 */
	if ix < 0x3fe00000 {
		if ix <= 0x3c600000 { /* |x| < 2**-57 */
			return pio2_hi + 1e-120
		}
		return pio2_hi - (x - (pio2_lo - x*R(x*x)))
	}
	/* x < -0.5 */
	if hx>>31 != 0 {
		z = (1.0 + x) * 0.5
		s = sqrt_f64(z)
		w = R(z)*s - pio2_lo
		return 2 * (pio2_hi - (s + w))
	}
	/* x > 0.5 */
	z = (1.0 - x) * 0.5
	s = sqrt_f64(z)
	df = s
	df = math.f64_from_bits(math.f64_bits(df) & 0xffffffff_00000000)
	c = (z - df*df) / (s + df)
	w = R(z)*s + c
	return 2 * (df + w)
}
acos_f32 :: proc(x: f32) -> f32 {
	return f32(acos_f64(f64(x)))
}

sinh :: proc(y: $T) -> T {
	NEAR_ZERO :: 1.0 / (1 << 27)

	x := f64(y)
	a := abs(x)
	r: f64
	switch {
	case a < NEAR_ZERO:
		return y
	case a < 1:
		z := a * a
		p := 1.0 / 121645100408832000
		p = p*z + 1.0/355687428096000
		p = p*z + 1.0/1307674368000
		p = p*z + 1.0/6227020800
		p = p*z + 1.0/39916800
		p = p*z + 1.0/362880
		p = p*z + 1.0/5040
		p = p*z + 1.0/120
		p = p*z + 1.0/6
		r = a + a*z*p
	case a < 22:
		e := exp_f64(a)
		r = 0.5 * (e - 1/e)
	case a < 709:
		r = 0.5 * exp_f64(a)
	case:
		h := exp_f64(0.5 * a)
		r = (0.5 * h) * h
	}
	return T(copy_sign_f64(r, x))
}

cosh :: proc(y: $T) -> T {
	NEAR_ZERO :: 1.0 / (1 << 27)

	a := abs(f64(y))
	switch {
	case a < NEAR_ZERO:
		return 1
	case a < 22:
		e := exp_f64(a)
		return T(0.5 * (e + 1/e))
	case a < 709:
		return T(0.5 * exp_f64(a))
	}
	h := exp_f64(0.5 * a)
	return T((0.5 * h) * h)
}

tanh :: proc(y: $T) -> T {
	P0 :: -9.64399179425052238628e-1
	P1 :: -9.92877231001918586564e1
	P2 :: -1.61468768441708447952e3
	Q0 :: +1.12811678491632931402e2
	Q1 :: +2.23548839060100448583e3
	Q2 :: +4.84406305325125486048e3

	MAXLOG :: 8.8029691931113054295988e+01 // log(2**127)

	x := f64(y)
	z := abs(x)
	switch {
	case z > 0.5*MAXLOG:
		if x < 0 {
			return -1
		}
		return 1
	case z >= 0.625:
		s := exp_f64(2 * z)
		z = 1 - 2/(s+1)
		if x < 0 {
			z = -z
		}
	case:
		if x == 0 {
			return T(x)
		}
		s := x * x
		z = x + x*s*((P0*s+P1)*s+P2)/(((s+Q0)*s+Q1)*s+Q2)
	}
	return T(z)
}

asinh :: proc(y: $T) -> T {
	// The original C code, the long comment, and the constants
	// below are from FreeBSD's /usr/src/lib/msun/src/s_asinh.c
	// and came with this notice.
	//
	// ====================================================
	// Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
	//
	// Developed at SunPro, a Sun Microsystems, Inc. business.
	// Permission to use, copy, modify, and distribute this
	// software is freely granted, provided that this notice
	// is preserved.
	// ====================================================

	LN2       :: 0h3FE62E42FEFA39EF
	NEAR_ZERO :: 1.0 / (1 << 28)
	LARGE     :: 1 << 28

	x := f64(y)

	if is_nan_f64(x) || is_inf_f64(x) {
		return T(x)
	}
	sign := false
	if x < 0 {
		x = -x
		sign = true
	}
	temp: f64
	switch {
	case x > LARGE:
		temp = ln_f64(x) + LN2
	case x > 2:
		temp = ln_f64(2*x + 1/(sqrt_f64(x*x+1)+x))
	case x < NEAR_ZERO:
		temp = x
	case:
		temp = log1p_f64(x + x*x/(1+sqrt_f64(1+x*x)))
	}

	if sign {
		temp = -temp
	}
	return T(temp)
}

acosh :: proc(y: $T) -> T {
	// The original C code, the long comment, and the constants
	// below are from FreeBSD's /usr/src/lib/msun/src/e_acosh.c
	// and came with this notice.
	//
	// ====================================================
	// Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
	//
	// Developed at SunPro, a Sun Microsystems, Inc. business.
	// Permission to use, copy, modify, and distribute this
	// software is freely granted, provided that this notice
	// is preserved.
	// ====================================================

	LARGE :: 1 << 28
	LN2   :: 0h3FE62E42FEFA39EF
	x := f64(y)
	switch {
	case x < 1 || is_nan_f64(x):
		return T(nan_f64())
	case x == 1:
		return 0
	case x >= LARGE:
		return T(ln_f64(x) + LN2)
	case x > 2:
		return T(ln_f64(2*x - 1/(x+sqrt_f64(x*x-1))))
	}
	t := x - 1
	return T(log1p_f64(t + sqrt_f64(2*t+t*t)))
}

atanh :: proc(y: $T) -> T {
	// The original C code, the long comment, and the constants
	// below are from FreeBSD's /usr/src/lib/msun/src/e_atanh.c
	// and came with this notice.
	//
	// ====================================================
	// Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
	//
	// Developed at SunPro, a Sun Microsystems, Inc. business.
	// Permission to use, copy, modify, and distribute this
	// software is freely granted, provided that this notice
	// is preserved.
	// ====================================================
	NEAR_ZERO :: 1.0 / (1 << 28)
	x := f64(y)
	switch {
	case x < -1 || x > 1 || is_nan_f64(x):
		return T(nan_f64())
	case x == 1:
		return T(inf_f64(1))
	case x == -1:
		return T(inf_f64(-1))
	}
	sign := false
	if x < 0 {
		x = -x
		sign = true
	}
	temp: f64
	switch {
	case x < NEAR_ZERO:
		temp = x
	case x < 0.5:
		temp = x + x
		temp = 0.5 * log1p_f64(temp+temp*x/(1-x))
	case:
		temp = 0.5 * log1p_f64((x+x)/(1-x))
	}
	if sign {
		temp = -temp
	}
	return T(temp)
}

ilogb_f32 :: proc(val: f32) -> int {
	switch {
	case val == 0:        return int(min(i32))
	case is_nan_f32(val): return int(max(i32))
	case is_inf_f32(val): return int(max(i32))
	}
	x, exp := normalize_f32(val)
	return int(((math.f32_bits(x))>>F32_SHIFT)&F32_MASK) - F32_BIAS + exp
}
ilogb_f64 :: proc(val: f64) -> int {
	switch {
	case val == 0:        return int(min(i32))
	case is_nan_f64(val): return int(max(i32))
	case is_inf_f64(val): return int(max(i32))
	}
	x, exp := normalize_f64(val)
	return int(((math.f64_bits(x))>>F64_SHIFT)&F64_MASK) - F64_BIAS + exp
}

logb_f32 :: proc(val: f32) -> f32 {
	switch {
	case val == 0:        return inf_f32(-1)
	case is_inf_f32(val): return inf_f32(+1)
	case is_nan_f32(val): return val
	}
	return f32(ilogb_f32(val))
}
logb_f64 :: proc(val: f64) -> f64 {
	switch {
	case val == 0:        return inf_f64(-1)
	case is_inf_f64(val): return inf_f64(+1)
	case is_nan_f64(val): return val
	}
	return f64(ilogb_f64(val))
}

nextafter_f32 :: proc(x, y: f32) -> (r: f32) {
	switch {
	case is_nan_f32(x) || is_nan_f32(y):
		r = nan_f32()
	case x == y:
		r = y
	case x == 0:
		r = copy_sign_f32(math.f32_from_bits(u32(1)), y)
	case (y > x) == (x > 0):
		r = math.f32_from_bits(math.f32_bits(x) + 1)
	case:
		r = math.f32_from_bits(math.f32_bits(x) - 1)
	}
	return
}
nextafter_f64 :: proc(x, y: f64) -> (r: f64) {
	switch {
	case is_nan_f64(x) || is_nan_f64(y):
		r = nan_f64()
	case x == y:
		r = y
	case x == 0:
		r = copy_sign_f64(math.f64_from_bits(u64(1)), y)
	case (y > x) == (x > 0):
		r = math.f64_from_bits(math.f64_bits(x) + 1)
	case:
		r = math.f64_from_bits(math.f64_bits(x) - 1)
	}
	return
}

hypot_f32 :: proc(x, y: f32) -> (r: f32) {
	return f32(hypot_f64(f64(x), f64(y)))
}
// hypot returns Sqrt(p*p + q*q), taking care to avoid unnecessary overflow and underflow.
//
// Special cases:
//	hypot(±Inf, q) = +Inf
//	hypot(p, ±Inf) = +Inf
//	hypot(NaN, q) = NaN
//	hypot(p, NaN) = NaN
hypot_f64 :: proc(x, y: f64) -> (r: f64) {
	p, q := abs(x), abs(y)
	switch {
	case is_inf_f64(p, 1) || is_inf_f64(q, 1):
		return inf_f64(1)
	case is_nan_f64(p) || is_nan_f64(q):
		return nan_f64()
	}
	if p < q {
		p, q = q, p
	}
	if p == 0 {
		return 0
	}
	q = q / p
	return p * sqrt_f64(1+q*q)
}

count_digits_of_base :: proc(value: $T, base: int) -> (digits: int) {
	assert(base >= 2, "base must be 2 or greater.")

	magnitude := u64(value) if value >= 0 else 0-u64(value)

	if base == 2 {
		digits = max(1, 64-int(_count_leading_zeros_u64(magnitude)))
	} else {
		digits = 1
		base := u64(base)
		for magnitude >= base {
			magnitude /= base
			digits += 1
		}
	}

	return
}

F16_DIG        :: 3
F16_EPSILON    :: 1.0 / (1 << 10)
F16_GUARD      :: 0
F16_MANT_DIG   :: 11
F16_MAX        :: 65504.0
F16_MAX_10_EXP :: 4
F16_MAX_EXP    :: 16
F16_MIN        :: 1.0 / (1 << 14)
F16_MIN_10_EXP :: -4
F16_MIN_EXP    :: -13
F16_NORMALIZE  :: 0
F16_RADIX      :: 2
F16_ROUNDS     :: 1

F32_DIG        :: 6
F32_EPSILON    :: 1.0 / (1 << 23)
F32_GUARD      :: 0
F32_MANT_DIG   :: 24
F32_MAX        :: 0h47efffffe0000000 // (2 - 1.0 / (1 << 23)) * (1 << 127)
F32_MAX_10_EXP :: 38
F32_MAX_EXP    :: 128
F32_MIN        :: 0h3810000000000000 // 1.0 / (1 << 126)
F32_MIN_10_EXP :: -37
F32_MIN_EXP    :: -125
F32_NORMALIZE  :: 0
F32_RADIX      :: 2
F32_ROUNDS     :: 1

F64_DIG        :: 15 // Number of representable decimal digits.
F64_EPSILON    :: 2.2204460492503131e-016 // Smallest number such that `1.0 + F64_EPSILON != 1.0`.
F64_MANT_DIG   :: 53 // Number of bits in the mantissa.
F64_MAX        :: 1.7976931348623158e+308 // Maximum representable value.
F64_MAX_10_EXP :: 308  // Maximum base-10 exponent yielding normalized value.
F64_MAX_EXP    :: 1024 // One greater than the maximum possible base-2 exponent yielding normalized value.
F64_MIN        :: 2.2250738585072014e-308 // Minimum positive normalized value.
F64_MIN_10_EXP :: -307  // Minimum base-10 exponent yielding normalized value.
F64_MIN_EXP    :: -1021 // One greater than the minimum possible base-2 exponent yielding normalized value.
F64_RADIX      :: 2     // Exponent radix.
F64_ROUNDS     :: 1     // Addition rounding: near.

F16_MASK  :: 0x1f
F16_SHIFT :: 16 - 6
F16_BIAS  :: 0xf

F32_MASK  :: 0xff
F32_SHIFT :: 32 - 9
F32_BIAS  :: 0x7f

F64_MASK  :: 0x7ff
F64_SHIFT :: 64 - 12
F64_BIAS  :: 0x3ff

INF_F32     :: f32(0h7F80_0000)
NEG_INF_F32 :: f32(0hFF80_0000)

// Constants upstream. A NaN that is a constant comes out as an infinity in Safe Odin, so these are made from their bits.
snan_f32 :: proc() -> f32 { return math.f32_from_bits(0x7F80_0001) }
qnan_f32 :: proc() -> f32 { return math.f32_from_bits(0x7FC0_0001) }

INF_F64     :: f64(0h7FF0_0000_0000_0000)
NEG_INF_F64 :: f64(0hFFF0_0000_0000_0000)

snan_f64 :: proc() -> f64 { return math.f64_from_bits(0x7FF0_0000_0000_0001) }
qnan_f64 :: proc() -> f64 { return math.f64_from_bits(0x7FF8_0000_0000_0001) }
