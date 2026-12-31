package math

import "std:math"

// Return the sine of θ in radians.
sin_f32 :: proc(theta: f32) -> f32 {
	return f32(_pure_sin_f64(f64(theta)))
}
sin_f64 :: proc(theta: f64) -> f64 {
	return _pure_sin_f64(theta)
}

// Return the cosine of θ in radians.
cos_f32 :: proc(theta: f32) -> f32 {
	return f32(_pure_cos_f64(f64(theta)))
}
cos_f64 :: proc(theta: f64) -> f64 {
	return _pure_cos_f64(theta)
}

sincos_f32 :: proc(x: f32) -> (sin, cos: f32) {
	s, c := _pure_sincos_f64(f64(x))
	return f32(s), f32(c)
}

sincos_f64 :: proc(x: f64) -> (sin, cos: f64) {
	return _pure_sincos_f64(x)
}

_trig_reduce_f64 :: proc(x: f64) -> (j: u64, z: f64) {
	if x < PI_OVER_4 {
		return 0, x
	}
	q, r, c := _payne_hanek_pi2_f64(x)
	return q*2, r+c
}

pow_f32 :: proc(x, power: f32) -> f32 {
	return f32(_pure_pow_f64(f64(x), f64(power)))
}
pow_f64 :: proc(x, power: f64) -> f64 {
	return _pure_pow_f64(x, power)
}

// `llvm.fmuladd` upstream, which is one rounding where the target has the instruction for it.
fmuladd_f32 :: proc(a, b, c: f32) -> f32 {
	when HAS_HW_FMA {
		return math.fused_mul_add_f32(a, b, c)
	} else {
		return a*b + c
	}
}
fmuladd_f64 :: proc(a, b, c: f64) -> f64 {
	when HAS_HW_FMA {
		return math.fused_mul_add_f64(a, b, c)
	} else {
		return a*b + c
	}
}

exp_f32 :: proc(x: f32) -> f32 {
	return f32(_pure_exp_f64(f64(x)))
}
exp_f64 :: proc(x: f64) -> f64 {
	return _pure_exp_f64(x)
}

sqrt_f32 :: proc(x: f32) -> f32 {
	return math.sqrt_f32(x)
}
sqrt_f64 :: proc(x: f64) -> f64 {
	return math.sqrt_f64(x)
}

ln_f64 :: proc(x: f64) -> f64 {
	// The original C code, the long comment, and the constants
	// below are from FreeBSD's /usr/src/lib/msun/src/e_log.c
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
	//
	// __ieee754_log(x)
	// Return the logarithm of x
	//
	// Method :
	//   1. Argument Reduction: find k and f such that
	//			x = 2**k * (1+f),
	//	   where  sqrt(2)/2 < 1+f < sqrt(2) .
	//
	//   2. Approximation of log(1+f).
	//	Let s = f/(2+f) ; based on log(1+f) = log(1+s) - log(1-s)
	//		 = 2s + 2/3 s**3 + 2/5 s**5 + .....,
	//	     	 = 2s + s*R
	//      We use a special Reme algorithm on [0,0.1716] to generate
	//	a polynomial of degree 14 to approximate R.  The maximum error
	//	of this polynomial approximation is bounded by 2**-58.45. In
	//	other words,
	//		        2      4      6      8      10      12      14
	//	    R(z) ~ L1*s +L2*s +L3*s +L4*s +L5*s  +L6*s  +L7*s
	//	(the values of L1 to L7 are listed in the program) and
	//	    |      2          14          |     -58.45
	//	    | L1*s +...+L7*s    -  R(z) | <= 2
	//	    |                             |
	//	Note that 2s = f - s*f = f - hfsq + s*hfsq, where hfsq = f*f/2.
	//	In order to guarantee error in log below 1ulp, we compute log by
	//		log(1+f) = f - s*(f - R)		(if f is not too large)
	//		log(1+f) = f - (hfsq - s*(hfsq+R)).	(better accuracy)
	//
	//	3. Finally,  log(x) = k*Ln2 + log(1+f).
	//			    = k*Ln2_hi+(f-(hfsq-(s*(hfsq+R)+k*Ln2_lo)))
	//	   Here Ln2 is split into two floating point number:
	//			Ln2_hi + Ln2_lo,
	//	   where n*Ln2_hi is always exact for |n| < 2000.
	//
	// Special cases:
	//	log(x) is NaN with signal if x < 0 (including -INF) ;
	//	log(+INF) is +INF; log(0) is -INF with signal;
	//	log(NaN) is that NaN with no signal.
	//
	// Accuracy:
	//	according to an error analysis, the error is always less than
	//	1 ulp (unit in the last place).
	//
	// Constants:
	// The hexadecimal values are the intended ones for the following
	// constants. The decimal values may be used, provided that the
	// compiler will convert from decimal to binary accurately enough
	// to produce the hexadecimal values shown.

	LN2_HI :: 0h3fe62e42_fee00000 // 6.93147180369123816490e-01
	LN2_LO :: 0h3dea39ef_35793c76 // 1.90821492927058770002e-10
	L1     :: 0h3fe55555_55555593 // 6.666666666666735130e-01
	L2     :: 0h3fd99999_9997fa04 // 3.999999999940941908e-01
	L3     :: 0h3fd24924_94229359 // 2.857142874366239149e-01
	L4     :: 0h3fcc71c5_1d8e78af // 2.222219843214978396e-01
	L5     :: 0h3fc74664_96cb03de // 1.818357216161805012e-01
	L6     :: 0h3fc39a09_d078c69f // 1.531383769920937332e-01
	L7     :: 0h3fc2f112_df3e5244 // 1.479819860511658591e-01

	switch {
	case is_nan_f64(x) || is_inf_f64(x, 1):
		return x
	case x < 0:
		return nan_f64()
	case x == 0:
		return inf_f64(-1)
	}

	// reduce
	f1, ki := frexp_f64(x)
	if f1 < SQRT_TWO/2 {
		f1 *= 2
		ki -= 1
	}
	f := f1 - 1
	k := f64(ki)

	// compute
	s := f / (2 + f)
	s2 := s * s
	s4 := s2 * s2
	t1 := s2 * (L1 + s4*(L3+s4*(L5+s4*L7)))
	t2 := s4 * (L2 + s4*(L4+s4*L6))
	R := t1 + t2
	hfsq := 0.5 * f * f
	return k*LN2_HI - ((hfsq - (s*(hfsq+R) + k*LN2_LO)) - f)
}

ln_f32 :: proc(x: f32) -> f32 { return f32(ln_f64(f64(x))) }
