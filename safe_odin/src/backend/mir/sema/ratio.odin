package sema

import "std:strings"

// An exact fraction, not always in lowest terms: what untyped constants with a fraction are computed in, so that they are rounded once, when
// they get a type. Magnitudes are little endian, 32 bits to a word, without zeros at the end; that of zero has no words.
Ratio :: struct {
	negative: bool,
	num, den: [dynamic]u32,
}

Ratio_Id :: distinct u32 // of `Checker.ratios`; zero is none: the constant is no more than its `flt_val`

// Past these a constant goes on as an f64.
@(private="file") MAX_DECIMALS :: 5000
@(private="file") MAX_WORDS    :: 2048

@(private="file")
trim :: proc(inout a: [dynamic]u32) {
	for len(a) > 0 && a[len(a)-1] == 0 { pop(inout a) }
}

@(private="file")
bit_count :: proc(a: []u32) -> int {
	if len(a) == 0 { return 0 }
	n := 32 * (len(a) - 1)
	for top := a[len(a)-1]; top != 0; top >>= 1 { n += 1 }
	return n
}

@(private="file")
magnitude_cmp :: proc(a, b: []u32) -> int {
	if len(a) != len(b) { return -1 if len(a) < len(b) else 1 }
	for i := len(a) - 1; i >= 0; i -= 1 {
		if a[i] != b[i] { return -1 if a[i] < b[i] else 1 }
	}
	return 0
}

@(private="file")
magnitude_add :: proc(a, b: []u32) -> [dynamic]u32 {
	out: [dynamic]u32
	carry := u64(0)
	for i in 0..<max(len(a), len(b)) {
		carry += u64(a[i]) if i < len(a) else 0
		carry += u64(b[i]) if i < len(b) else 0
		append(inout out, u32(carry&0xffff_ffff))
		carry >>= 32
	}
	if carry != 0 { append(inout out, u32(carry)) }
	return out
}

// `a - b`, where `b` is not the larger one.
@(private="file")
magnitude_sub :: proc(a, b: []u32) -> [dynamic]u32 {
	out: [dynamic]u32
	borrowed := u64(0)
	for i in 0..<len(a) {
		less := borrowed + (u64(b[i]) if i < len(b) else 0)
		borrowed = 1 if u64(a[i]) < less else 0
		append(inout out, u32((u64(a[i])+borrowed<<32-less)&0xffff_ffff))
	}
	trim(inout out)
	return out
}

@(private="file")
magnitude_mul :: proc(a, b: []u32) -> [dynamic]u32 {
	out := make([dynamic]u32, len(a)+len(b))
	for i in 0..<len(a) {
		carry := u64(0)
		for j in 0..<len(b) {
			carry += u64(a[i])*u64(b[j]) + u64(out[i+j])
			out[i+j] = u32(carry & 0xffff_ffff)
			carry >>= 32
		}
		out[i+len(b)] = u32(carry)
	}
	trim(inout out)
	return out
}

@(private="file")
magnitude_shl :: proc(a: []u32, by: int) -> [dynamic]u32 {
	out: [dynamic]u32
	if len(a) == 0 { return out }
	for _ in 0..<by/32 { append(inout out, 0) }
	carry, bits := u64(0), uint(by%32)
	for x in a {
		carry |= u64(x) << bits
		append(inout out, u32(carry&0xffff_ffff))
		carry >>= 32
	}
	append(inout out, u32(carry))
	trim(inout out)
	return out
}

// Knuth's algorithm D. `b` is not zero.
@(private="file")
magnitude_div :: proc(a, b: []u32) -> (quotient, remainder: [dynamic]u32) {
	q, r: [dynamic]u32
	if magnitude_cmp(a, b) < 0 {
		for x in a { append(inout r, x) }
		return q, r
	}
	if len(b) == 1 {
		q = make([dynamic]u32, len(a))
		rest := u64(0)
		for i := len(a) - 1; i >= 0; i -= 1 {
			rest = rest<<32 | u64(a[i])
			q[i] = u32(rest / u64(b[0]))
			rest %= u64(b[0])
		}
		if rest != 0 { append(inout r, u32(rest)) }
		trim(inout q)
		return q, r
	}
	// So far to the left that the first digit of the divisor is at least half of the base.
	shift := 32*len(b) - bit_count(b)
	v := magnitude_shl(b, shift)
	u := magnitude_shl(a, shift)
	for len(u) <= len(a) { append(inout u, 0) }
	n, m := len(v), len(a)-len(b)
	q = make([dynamic]u32, m+1)
	first, second := u64(v[n-1]), u64(v[n-2])
	for j := m; j >= 0; j -= 1 {
		top := u64(u[j+n])<<32 | u64(u[j+n-1])
		guess, rest := top/first, top%first
		for guess>>32 != 0 || guess*second > rest<<32|u64(u[j+n-2]) {
			guess -= 1
			rest += first
			if rest>>32 != 0 { break }
		}
		borrowed, carry := u64(0), u64(0)
		for i in 0..<n {
			carry += guess * u64(v[i])
			less := carry&0xffff_ffff + borrowed
			have := u64(u[i+j])
			borrowed = 1 if have < less else 0
			u[i+j] = u32((have + borrowed<<32 - less) & 0xffff_ffff)
			carry >>= 32
		}
		less, have := carry+borrowed, u64(u[j+n])
		u[j+n] = u32((have + 1<<32 - less) & 0xffff_ffff)
		if have < less { // one too many
			guess -= 1
			over := u64(0)
			for i in 0..<n {
				over += u64(u[i+j]) + u64(v[i])
				u[i+j] = u32(over & 0xffff_ffff)
				over >>= 32
			}
			u[j+n] = u32((u64(u[j+n]) + over) & 0xffff_ffff)
		}
		q[j] = u32(guess)
	}
	trim(inout q)
	// The remainder, back to the right.
	for i in 0..<n {
		pair := u64(u[i]) | u64(u[i+1])<<32
		append(inout r, u32(pair>>uint(shift)&0xffff_ffff))
	}
	trim(inout r)
	return q, r
}

// The 62 bits of `a` above its lowest `from`.
@(private="file")
leading :: proc(a: []u32, from: int) -> int {
	word :: proc(a: []u32, i: int) -> u64 { return u64(a[i]) if i < len(a) else 0 }
	at, bits := from/32, uint(from%32)
	low := word(a, at) | word(a, at+1)<<32
	if bits > 0 { low = low>>bits | word(a, at+2)<<(64-bits) }
	return int(low & (1<<62 - 1))
}

// `a*x + b*y`, which is not negative, where `x` and `y` have less than 31 bits and different signs.
@(private="file")
combine :: proc(a, b: []u32, x, y: int) -> [dynamic]u32 {
	out: [dynamic]u32
	carry := 0
	for i in 0..<max(len(a), len(b)) {
		carry += (int(a[i]) if i < len(a) else 0) * x
		carry += (int(b[i]) if i < len(b) else 0) * y
		append(inout out, u32(u64(carry)&0xffff_ffff))
		carry >>= 32
	}
	trim(inout out)
	return out
}

// Euclid's algorithm the way of Lehmer: as long as the leading bits alone say what the next quotients are, these steps are
// taken on them, and then all at once on the whole numbers.
@(private="file")
common_divisor :: proc(x, y: []u32) -> [dynamic]u32 {
	a, b: [dynamic]u32
	for d in x { append(inout a, d) }
	for d in y { append(inout b, d) }
	if magnitude_cmp(a[:], b[:]) < 0 {
		larger := b
		b = a
		a = larger
	}
	for len(b) > 0 {
		p, q, r, s := 1, 0, 0, 1
		if len(b) > 2 {
			from := bit_count(a[:]) - 62
			m, n := leading(a[:], from), leading(b[:], from)
			for n+r > 0 && n+s > 0 {
				times := (m + p) / (n + r)
				if times != (m+q)/(n+s) || times >= 1<<30 { break }
				next_r, next_s := p-times*r, q-times*s
				if abs(next_r) >= 1<<30 || abs(next_s) >= 1<<30 { break }
				p, q, r, s = r, s, next_r, next_s
				m, n = n, m-times*n
			}
		}
		if q == 0 {
			_, rest := magnitude_div(a[:], b[:])
			a = b
			b = rest
		} else {
			first, second := combine(a[:], b[:], p, q), combine(a[:], b[:], r, s)
			a = first
			b = second
		}
	}
	return a
}

// `den` is not zero. To find what both are multiples of takes long, so that is left until they are too large without it.
@(private="file")
make_ratio :: proc(negative: bool, sink num: [dynamic]u32, sink den: [dynamic]u32) -> Ratio {
	if len(num) == 0 { return ratio_of_wide(Wide{}) }
	if len(num) <= MAX_WORDS && len(den) <= MAX_WORDS { return Ratio{negative, num, den} }
	a := common_divisor(num[:], den[:])
	p, _ := magnitude_div(num[:], a[:])
	q, _ := magnitude_div(den[:], a[:])
	return Ratio{negative, p, q}
}

@(private="file")
ratio_of_wide :: proc(v: Wide) -> Ratio {
	a, num, den := w_abs(v), [dynamic]u32{}, [dynamic]u32{}
	for part in ([2]u64{a.lo, a.hi}) {
		append(inout num, u32(part&0xffff_ffff))
		append(inout num, u32(part>>32))
	}
	trim(inout num)
	append(inout den, 1)
	return Ratio{w_negative(v), num, den}
}

// What a decimal literal says. It has no sign, and there is no answer for one that is zero: that is an f64, which has a sign.
@(private)
parse_ratio :: proc(text: string) -> (value: Ratio, ok: bool) {
	num, den: [dynamic]u32
	scale := 0
	after, digits := false, len(text)
	for i in 0..<len(text) {
		x := text[i]
		if x == 'e' || x == 'E' { digits = i; break }
		if x == '.' { after = true; continue }
		if x < '0' || x > '9' { return Ratio{}, false }
		scale -= 1 if after else 0
		append_digit(inout num, u32(x-'0'))
		if len(num) > MAX_WORDS { return Ratio{}, false }
	}
	if digits < len(text) {
		exponent, valid := strings.parse_int(strings.trim_prefix(text[digits+1:], "+"))
		if !valid || abs(exponent) > MAX_DECIMALS { return Ratio{}, false }
		scale += exponent
	}
	if len(num) == 0 || abs(scale) > MAX_DECIMALS { return Ratio{}, false }
	append(inout den, 1)
	for _ in 0..<scale { append_digit(inout num, 0) }
	for _ in scale..<0 { append_digit(inout den, 0) }
	return make_ratio(false, sink num, sink den), true
}

@(private="file")
append_digit :: proc(inout a: [dynamic]u32, digit: u32) {
	carry := u64(digit)
	for i in 0..<len(a) {
		carry += u64(a[i]) * 10
		a[i] = u32(carry & 0xffff_ffff)
		carry >>= 32
	}
	if carry != 0 { append(inout a, u32(carry)) }
}

// The nearest number of a format, a tie going to the even one: 52 and 1023 for an f64, 23 and 127 for an f32. An infinity if it is too large.
@(private="file")
ratio_to_float :: proc(r: Ratio, mantissa_bits, bias: int) -> f64 {
	if len(r.num) == 0 { return 0 }
	// The quotient gets two bits more than there is room for, or one; what is below them only counts as being there.
	exponent := bit_count(r.num[:]) - bit_count(r.den[:]) - mantissa_bits - 2
	lowest := 1 - bias - mantissa_bits - 1 // half of the smallest subnormal number
	exponent = max(exponent, lowest)
	a, b := magnitude_shl(r.num[:], max(-exponent, 0)), magnitude_shl(r.den[:], max(exponent, 0))
	q, rest := magnitude_div(a[:], b[:])
	mantissa := u64(q[0]) if len(q) > 0 else 0
	if len(q) > 1 { mantissa |= u64(q[1]) << 32 }
	inexact := len(rest) > 0
	for mantissa>>uint(mantissa_bits+2) != 0 {
		inexact ||= mantissa&1 != 0
		mantissa >>= 1
		exponent += 1
	}
	odd := mantissa&1 != 0
	mantissa >>= 1
	exponent += 1
	if odd && (inexact || mantissa&1 != 0) { mantissa += 1 }
	v := f64(mantissa)
	if exponent > bias { exponent = bias + 1 } // infinite, whatever the mantissa
	for _ in 0..<exponent { v *= 2 }
	for _ in exponent..<0 { v /= 2 }
	if mantissa_bits == 23 { v = f64(f32(v)) }
	return -v if r.negative else v
}

// Constants: `flt_val` is always there, rounded to an f64, and next to it the exact value where it is known.

@(private)
exact :: proc(inout c: Checker, e: Expr, sink r: Ratio) -> Expr {
	out := e
	out.kind, out.flt_val = .Const_Float, ratio_to_float(r, 52, 1023)
	if len(r.num) > MAX_WORDS || len(r.den) > MAX_WORDS {
		out.ratio = 0
		return out
	}
	append(inout c.ratios, sink r)
	out.ratio = Ratio_Id(len(c.ratios))
	return out
}

// An untyped integer next to a number with a fraction.
@(private)
exact_int :: proc(inout c: Checker, e: Expr) -> Expr {
	if e.ratio == 0 { return exact(inout c, e, ratio_of_wide(e.int_val)) }
	out := e
	out.kind = .Const_Float
	return out
}

@(private)
round_ratio :: proc(c: Checker, id: Ratio_Id, single: bool) -> f64 {
	return ratio_to_float(c.ratios[int(id)-1], 23, 127) if single else ratio_to_float(c.ratios[int(id)-1], 52, 1023)
}

@(private)
ratio_to_wide :: proc(c: Checker, id: Ratio_Id) -> (v: Wide, ok: bool) { return whole_number(c.ratios[int(id)-1]) }

// The integer that it is, if it is one.
@(private="file")
whole_number :: proc(r: Ratio) -> (v: Wide, ok: bool) {
	q, rest := magnitude_div(r.num[:], r.den[:])
	if len(rest) > 0 || bit_count(q[:]) > 126 { return Wide{}, false }
	part: [4]u64
	for x, i in q { part[i] = u64(x) }
	v = Wide{part[3]<<32|part[2], part[1]<<32|part[0]}
	return w_neg(v) if r.negative else v, true
}

// An untyped integer that arithmetic reached or a literal says. No type has room for one beyond 2^64, but on the way to an f64
// such numbers are common: `1e10 * 1e10`. Then `ratio` is its value, and `int_val` one that does not fit either.
@(private)
fit_large :: proc(c: Checker, e: Expr) -> Expr {
	out := e
	if v, ok := ratio_to_wide(c, e.ratio); ok && !w_exceeds(v, Wide{1, 0}) {
		out.int_val, out.flt_val, out.ratio = v, 0, 0
		return out
	}
	out.int_val = Wide{3<<62, 0} if e.flt_val < 0 else Wide{1<<62, 0}
	return out
}

// `a op b` for untyped integers, however large. There is no answer if the result is out of all bounds, or for the operations on bits.
@(private)
large_fold :: proc(inout c: Checker, op: Op, a, b: Expr) -> (value: Expr, ok: bool) {
	if op == .And || op == .Or || op == .Xor || op == .And_Not { return Expr{}, false }
	x, y := exact_int(inout c, a), exact_int(inout c, b)
	remainder := op == .Mod || op == .Mod_Mod
	out, known := ratio_fold(inout c, .Quo if remainder else op, x, y)
	if !known || out.ratio == 0 { return Expr{}, false }
	if remainder || op == .Quo { out = truncated(inout c, out) }
	if remainder && out.ratio != 0 {
		whole, _ := ratio_fold(inout c, .Mul, out, y)
		if whole.ratio == 0 { return Expr{}, false }
		out, _ = ratio_fold(inout c, .Sub, x, whole)
		if op == .Mod_Mod && out.flt_val != 0 && (out.flt_val < 0) != (y.flt_val < 0) { out, _ = ratio_fold(inout c, .Add, out, y) }
	}
	if out.ratio == 0 { return Expr{}, false }
	out.kind = .Const_Int
	return fit_large(c, out), true
}

// The bits that an untyped integer can be shifted by.
@(private) MAX_SHIFT :: 32 * MAX_WORDS

// `1 << 64 - 1` and the like. Rounding towards zero is no shift, so there is no answer for `>>` of a negative number.
@(private)
large_shift :: proc(inout c: Checker, op: Op, a: Expr, by: int) -> (value: Expr, ok: bool) {
	one: [dynamic]u32
	append(inout one, 1)
	power := exact(inout c, a, Ratio{false, magnitude_shl(one[:], by), one})
	if power.ratio == 0 || op == .Shr && (a.flt_val < 0 || a.ratio == 0) { return Expr{}, false }
	power.kind = .Const_Int
	return large_fold(inout c, .Mul if op == .Shl else .Quo, a, power)
}

@(private="file")
truncated :: proc(inout c: Checker, e: Expr) -> Expr {
	r := without_fraction(c.ratios[int(e.ratio)-1])
	return exact(inout c, e, sink r)
}

@(private="file")
without_fraction :: proc(r: Ratio) -> Ratio {
	whole, _ := magnitude_div(r.num[:], r.den[:])
	one: [dynamic]u32
	append(inout one, 1)
	return Ratio{r.negative && len(whole) > 0, whole, one}
}

// The same as an integer, if there is room for it.
@(private)
ratio_truncate :: proc(c: Checker, id: Ratio_Id) -> (v: Wide, ok: bool) { return whole_number(without_fraction(c.ratios[int(id)-1])) }

@(private)
int_cmp :: proc(inout c: Checker, a, b: Expr) -> int {
	if a.ratio == 0 && b.ratio == 0 { return w_cmp(a.int_val, b.int_val) }
	x, y := exact_int(inout c, a), exact_int(inout c, b)
	return float_cmp(c, x, y)
}

// Negative, zero or positive, as `a` is less than, equal to or greater than `b`.
@(private="file")
ratio_cmp :: proc(x, y: Ratio) -> int {
	if x.negative != y.negative { return -1 if x.negative else 1 }
	left, right := magnitude_mul(x.num[:], y.den[:]), magnitude_mul(y.num[:], x.den[:])
	order := magnitude_cmp(left[:], right[:])
	return -order if x.negative else order
}

// The same for two constants with a fraction.
@(private)
float_cmp :: proc(c: Checker, a, b: Expr) -> int {
	if a.ratio != 0 && b.ratio != 0 { return ratio_cmp(c.ratios[int(a.ratio)-1], c.ratios[int(b.ratio)-1]) }
	return -1 if a.flt_val < b.flt_val else 1 if a.flt_val > b.flt_val else 0
}

@(private)
float_negate :: proc(inout c: Checker, e: Expr) -> Expr {
	out := e
	out.flt_val = -e.flt_val
	return out if e.ratio == 0 else ratio_negate(inout c, e)
}

@(private="file")
ratio_negate :: proc(inout c: Checker, e: Expr) -> Expr {
	r := clone(c.ratios[int(e.ratio)-1])
	r.negative = !r.negative && len(r.num) > 0
	return exact(inout c, e, sink r)
}

// `a op b` for the four operations. There is no answer for a division by zero.
@(private)
ratio_fold :: proc(inout c: Checker, op: Op, a, b: Expr) -> (value: Expr, ok: bool) {
	x, y := clone(c.ratios[int(a.ratio)-1]), clone(c.ratios[int(b.ratio)-1])
	#partial switch op {
	case .Mul: return exact(inout c, a, make_ratio(x.negative != y.negative, magnitude_mul(x.num[:], y.num[:]), magnitude_mul(x.den[:], y.den[:]))), true
	case .Quo:
		if len(y.num) == 0 { return Expr{}, false }
		return exact(inout c, a, make_ratio(x.negative != y.negative, magnitude_mul(x.num[:], y.den[:]), magnitude_mul(x.den[:], y.num[:]))), true
	case .Add, .Sub:
		if op == .Sub { y.negative = !y.negative }
		left, right := magnitude_mul(x.num[:], y.den[:]), magnitude_mul(y.num[:], x.den[:])
		den := magnitude_mul(x.den[:], y.den[:])
		if x.negative == y.negative { return exact(inout c, a, make_ratio(x.negative, magnitude_add(left[:], right[:]), sink den)), true }
		if magnitude_cmp(left[:], right[:]) >= 0 { return exact(inout c, a, make_ratio(x.negative, magnitude_sub(left[:], right[:]), sink den)), true }
		return exact(inout c, a, make_ratio(y.negative, magnitude_sub(right[:], left[:]), sink den)), true
	}
	return Expr{}, false
}
