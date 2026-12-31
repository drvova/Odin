package sema

import "std:strings"

// A 128-bit integer in two's complement: what constant expressions are computed in. The language has
// no such type, and needs none: only its compiler has to add numbers of which one does not fit an i64
// and the other not a u64.
Wide :: struct { hi, lo: u64 }

wide :: proc(v: int) -> Wide { return Wide{max(u64) if v < 0 else 0, u64(v)} }
wide_u64 :: proc(v: u64) -> Wide { return Wide{0, v} }

w_negative :: proc(a: Wide) -> bool { return a.hi>>63 != 0 }
w_is_zero  :: proc(a: Wide) -> bool { return a.hi == 0 && a.lo == 0 }

w_not :: proc(a: Wide) -> Wide { return Wide{~a.hi, ~a.lo} }
w_neg :: proc(a: Wide) -> Wide { return w_add(w_not(a), Wide{0, 1}) }
w_abs :: proc(a: Wide) -> Wide { return w_neg(a) if w_negative(a) else a }
w_and :: proc(a, b: Wide) -> Wide { return Wide{a.hi & b.hi, a.lo & b.lo} }
w_or  :: proc(a, b: Wide) -> Wide { return Wide{a.hi | b.hi, a.lo | b.lo} }
w_xor :: proc(a, b: Wide) -> Wide { return Wide{a.hi ~ b.hi, a.lo ~ b.lo} }

w_add :: proc(a, b: Wide) -> Wide {
	lo := a.lo + b.lo
	return Wide{a.hi + b.hi + (1 if lo < a.lo else 0), lo}
}
w_sub :: proc(a, b: Wide) -> Wide { return w_add(a, w_neg(b)) }

// Modulo 2^128, like the rest.
w_mul :: proc(a, b: Wide) -> Wide {
	HALF :: u64(0xffff_ffff)
	a0, a1, b0, b1 := a.lo & HALF, a.lo >> 32, b.lo & HALF, b.lo >> 32
	low := a0*b0
	mid := a1*b0 + low>>32
	other := a0*b1 + mid & HALF
	return Wide{a1*b1 + mid>>32 + other>>32 + a.hi*b.lo + a.lo*b.hi, other<<32 | low & HALF}
}

// Rounds towards zero, and the remainder has the sign of `a`. `b` is not zero.
w_div :: proc(a, b: Wide) -> (quotient, remainder: Wide) {
	x, y := w_abs(a), w_abs(b)
	q, r: Wide
	for i := 127; i >= 0; i -= 1 {
		r = w_or(w_shl(r, 1), w_and(w_shr(x, i), Wide{0, 1}))
		q = w_shl(q, 1)
		if !w_below(r, y) { r, q = w_sub(r, y), w_or(q, Wide{0, 1}) }
	}
	if w_negative(a) != w_negative(b) { q = w_neg(q) }
	if w_negative(a) { r = w_neg(r) }
	return q, r
}

w_shl :: proc(a: Wide, by: int) -> Wide {
	if by <= 0 { return a }
	if by >= 128 { return Wide{} }
	if by >= 64 { return Wide{a.lo << uint(by-64), 0} }
	return Wide{a.hi << uint(by) | a.lo >> uint(64-by), a.lo << uint(by)}
}

// Keeps the sign.
w_shr :: proc(a: Wide, by: int) -> Wide {
	if by <= 0 { return a }
	sign := max(u64) if w_negative(a) else 0
	if by >= 128 { return Wide{sign, sign} }
	if by >= 64 { return Wide{sign, a.hi if by == 64 else a.hi >> uint(by-64) | sign << uint(128-by)} }
	return Wide{a.hi >> uint(by) | sign << uint(64-by), a.lo >> uint(by) | a.hi << uint(64-by)}
}

@(private="file") w_below :: proc(a, b: Wide) -> bool { return a.hi < b.hi || a.hi == b.hi && a.lo < b.lo } // without signs

// Whether `a` is further from zero than `limit`, which is not negative.
w_exceeds :: proc(a, limit: Wide) -> bool { return w_below(limit, w_abs(a)) }

// Negative, zero or positive, as `a` is less than, equal to or greater than `b`.
w_cmp :: proc(a, b: Wide) -> int {
	if a.hi == b.hi && a.lo == b.lo { return 0 }
	SIGN :: u64(1)<<63
	return -1 if w_below(Wide{a.hi ~ SIGN, a.lo}, Wide{b.hi ~ SIGN, b.lo}) else 1
}
w_min :: proc(a, b: Wide) -> Wide { return a if w_cmp(a, b) <= 0 else b }
w_max :: proc(a, b: Wide) -> Wide { return a if w_cmp(a, b) >= 0 else b }

w_fits_int :: proc(a: Wide) -> bool { return a.hi == (max(u64) if a.lo>>63 != 0 else 0) }

// The nearest `int`, for what has been checked or is only shown to somebody.
w_int :: proc(a: Wide) -> int {
	if w_fits_int(a) { return int(i64(a.lo)) }
	return min(int) if w_negative(a) else max(int)
}

w_f64 :: proc(a: Wide) -> f64 {
	m, scale := w_scaled(a)
	v := f64(m)*scale
	return -v if w_negative(a) else v
}

// Rounded once, to what an `f32` can hold.
w_f32 :: proc(a: Wide) -> f64 {
	m, scale := w_scaled(a)
	v := f64(f32(m))*scale
	return -v if w_negative(a) else v
}

// The leading 64 bits and what they count. The last bit tells if anything but zeros was cut off, so
// that rounding them gives the same as rounding the whole.
@(private="file")
w_scaled :: proc(a: Wide) -> (m: u64, scale: f64) {
	x, by, lost := w_abs(a), f64(1), u64(0)
	for x.hi != 0 {
		lost |= x.lo & 1
		x = Wide{x.hi >> 1, x.lo >> 1 | x.hi << 63}
		by *= 2
	}
	return x.lo | lost, by
}

// Rounds towards zero; `v` is less than 2^127 either way.
w_from_f64 :: proc(v: f64) -> Wide {
	m := abs(v)
	hi := u64(m/18446744073709551616.0)
	w := Wide{hi, u64(m - f64(hi)*18446744073709551616.0)}
	return w_neg(w) if v < 0 else w
}

w_text :: proc(a: Wide) -> String {
	digits: [dynamic]u8
	left := a // with its sign, since the least number has no positive counterpart
	for {
		q, r := w_div(left, Wide{0, 10})
		append(inout digits, u8('0' + w_abs(r).lo))
		left = q
		if w_is_zero(left) { break }
	}
	if w_negative(a) { append(inout digits, '-') }
	b: strings.Builder
	for i := len(digits)-1; i >= 0; i -= 1 { strings.write_byte(inout b, digits[i]) }
	return strings.finish(sink b)
}

// An integer literal, `_` between the digits and all; it is never negative.
w_parse :: proc(text: string) -> (v: Wide, ok: bool) {
	base, at := u64(10), 0
	if len(text) > 2 && text[0] == '0' {
		switch text[1] {
		case 'x': base, at = 16, 2
		case 'o': base, at = 8, 2
		case 'b': base, at = 2, 2
		case 'd': base, at = 10, 2
		case 'z': base, at = 12, 2
		}
	}
	w: Wide
	some := false
	for i in at..<len(text) {
		c := text[i]
		d := u64(99)
		switch c {
		case '_': continue
		case '0'..='9': d = u64(c-'0')
		case 'a'..='f': d = u64(c-'a')+10
		case 'A'..='F': d = u64(c-'A')+10
		}
		if d >= base { return Wide{}, false }
		if w.hi > (u64(1)<<63-1)/base { return Wide{}, false }
		w = w_add(w_mul(w, Wide{0, base}), Wide{0, d})
		if w_negative(w) { return Wide{}, false }
		some = true
	}
	return w, some
}
