package math

import "std:math"

cbrt_f32 :: proc(x: f32) -> f32 { return f32(cbrt_f64(f64(x))) }

// cbrt returns the cube root of x.
//
// Special cases are:
//
//	cbrt(±0) = ±0
//	cbrt(±Inf) = ±Inf
//	cbrt(NaN) = NaN
cbrt_f64 :: proc(x: f64) -> f64 {
	// http://www.netlib.org/fdlibm/s_cbrt.c and came with this notice.
	//
	// ====================================================
	// Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
	//
	// Developed at SunSoft, a Sun Microsystems, Inc. business.
	// Permission to use, copy, modify, and distribute this
	// software is freely granted, provided that this notice
	// is preserved.
	// ====================================================

	B1 :: 715094163 // (682-0.03306235651)*2**20
	B2 :: 696219795 // (664-0.03306235651)*2**20
	SMALLEST_NORMAL :: 0h0010000000000000 // 2.22507385850720138309e-308 == 2**-1022

	C :: 0h3FE15F15F15F15F1 // 5.42857142857142815906e-01  == 19/35
	D :: 0hBFE691DE2532C834 // -7.05306122448979611050e-01 == -864/1225
	E :: 0h3FF6A0EA0EA0EA0F // 1.41428571428571436819e+00  == 99/70
	F :: 0h3FF9B6DB6DB6DB6E // 1.60714285714285720630e+00  == 45/28
	G :: 0h3FD6DB6DB6DB6DB7 // 3.57142857142857150787e-01  == 5/14

	x := x

	switch {
	case x == 0 || is_nan_f64(x) || is_inf_f64(x, 0):
		return x
	}

	sign := false
	if x < 0 {
		x = -x
		sign = true
	}

	// Approximate cbrt (5-bits)
	t := math.f64_from_bits((math.f64_bits(x))/3 + B1<<32)
	if x < SMALLEST_NORMAL {
		t = f64(1 << 54)
		t *= x
		t = math.f64_from_bits((math.f64_bits(t))/3 + B2<<32)
	}

	// Approximate cbrt (23-bits)
	r := t * t / x
	s := C + r*t
	t *= G + F/(s+E+D/s)

	// Truncate to 22 bits, make larger than cbrt(x)
	t = math.f64_from_bits((math.f64_bits(t))&(0xffffffffc<<28) + 1<<30)

	// Single step of Newton-Raphson iteration to 53 bits with error less than 0.667ulps
	s = t * t // t*t is exact
	r = x / s
	w := t + t
	r = (r - t) / (w + r) // r-s is exact
	t = t + t*r

	// Restore sign
	if sign {
		t = -t
	}
	return t
}
