// Numbers from text and text from numbers, as `core:strconv` has them, for what a JSON number may look like.
package strconv

import "std:math"
import "std:strings"

@(private)
MANT_BITS :: 52
@(private)
EXP_BITS :: 11
@(private)
BIAS :: -1023

@(private, rodata)
POW10 := [23]f64{
	1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9,
	1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19,
	1e20, 1e21, 1e22,
}

@(private, rodata)
POWER_TABLE := [9]int{1, 3, 6, 9, 13, 16, 19, 23, 26}

@(private)
MAX_SIG_DIGITS :: 19 // 10^19 - 1 < 2^64

// Rounded correctly. What is too large is an infinity. `str` is a number as JSON has it.
parse_f64 :: proc(str: string) -> f64 {
	// The value is `mantissa * 10^exp`, or less than one unit of the mantissa above that if digits were dropped.
	mantissa: u64
	exp, digits := 0, 0
	trunc, saw_dot := false, false
	neg := str[0] == '-'
	i := 1 if neg else 0
	for ; i < len(str); i += 1 {
		if str[i] == '.' {
			saw_dot = true
			continue
		}
		if str[i] < '0' || str[i] > '9' {
			break
		}
		if digits < MAX_SIG_DIGITS {
			mantissa = mantissa*10 + u64(str[i]-'0')
			if mantissa != 0 {
				digits += 1
			}
			if saw_dot {
				exp -= 1
			}
		} else {
			trunc = true
			if !saw_dot {
				exp += 1
			}
		}
	}
	if i < len(str) {
		i += 1 // the `e`
		exp_neg := str[i] == '-'
		if exp_neg || str[i] == '+' {
			i += 1
		}
		x := 0
		for ; i < len(str); i += 1 {
			// Larger exponents overflow or underflow anyway, however long the number is.
			if x < 1<<52 {
				x = x*10 + int(str[i]-'0')
			}
		}
		exp += -x if exp_neg else x
	}

	// Clinger's fast path algorithm: both factors are exact, so there is one rounding.
	if !trunc && mantissa <= 1<<MANT_BITS && exp >= -22 && exp <= 22 {
		f := f64(mantissa)
		if exp < 0 {
			f /= POW10[-exp]
		} else {
			f *= POW10[exp]
		}
		return -f if neg else f
	}

	// Eisel-Lemire's fast float algorithm
	b := fast_float_compute_float(exp, mantissa)
	if trunc && b != fast_float_compute_float(exp, mantissa+1) {
		d: Decimal
		set(inout d, str)
		return math.f64_from_bits(decimal_to_float_bits(inout d))
	}
	if neg {
		b |= u64(1) << (MANT_BITS + EXP_BITS)
	}
	return math.f64_from_bits(b)
}

@(private)
float_bits :: proc(d: Decimal, mant: u64, exp: int) -> u64 {
	bits := mant & (u64(1)<<MANT_BITS - 1)
	bits |= u64((exp-BIAS)&(1<<EXP_BITS-1)) << MANT_BITS
	if d.neg {
		bits |= u64(1) << (MANT_BITS + EXP_BITS)
	}
	return bits
}

// Converts a decimal number to its floating-point representation and returns the resulting bits
@(private)
decimal_to_float_bits :: proc(inout d: Decimal) -> u64 {
	INFINITY :: 1<<EXP_BITS - 1 + BIAS

	if d.count == 0 {
		return float_bits(d, 0, BIAS)
	}

	if d.decimal_point > 310 {
		return float_bits(d, 0, INFINITY)
	} else if d.decimal_point < -330 {
		return float_bits(d, 0, BIAS)
	}

	exp := 0
	for d.decimal_point > 0 {
		n := 27 if d.decimal_point >= len(POWER_TABLE) else POWER_TABLE[d.decimal_point]
		shift(inout d, -n)
		exp += n
	}
	for d.decimal_point < 0 || d.decimal_point == 0 && d.digits[0] < '5' {
		n := 27 if -d.decimal_point >= len(POWER_TABLE) else POWER_TABLE[-d.decimal_point]
		shift(inout d, n)
		exp -= n
	}

	// go from [0.5, 1) to [1, 2)
	exp -= 1

	// Min rep exp is 1+bias
	if exp < BIAS+1 {
		n := BIAS + 1 - exp
		shift(inout d, -n)
		exp += n
	}

	if exp-BIAS >= 1<<EXP_BITS-1 {
		return float_bits(d, 0, INFINITY)
	}

	// Extract 1 + mantbits
	shift(inout d, 1+MANT_BITS)
	mant := rounded_integer(d)

	// Rounding for shift down
	if mant == 2<<MANT_BITS {
		mant >>= 1
		exp += 1
		if exp-BIAS >= 1<<EXP_BITS-1 {
			return float_bits(d, 0, INFINITY)
		}
	}

	// Check for denormalized mantissa
	if mant&(1<<MANT_BITS) == 0 {
		exp = BIAS
	}

	return float_bits(d, mant, exp)
}

// The shortest text that reads back as the same number: fixed notation for 1e-6 <= |x| < 1e21,
// with ".0" when it would otherwise read as an integer, and exponent notation outside it. Not for infinities and NaNs.
write_f64 :: proc(inout b: strings.Builder, val: f64) {
	bits := math.f64_bits(val)
	neg := bits>>(EXP_BITS+MANT_BITS) != 0
	exp := int(bits>>MANT_BITS) & (1<<EXP_BITS - 1)
	mant := bits & (u64(1)<<MANT_BITS - 1)

	if exp == 0 { // denormalized
		exp += 1
	} else {
		mant |= u64(1) << MANT_BITS
	}
	exp += BIAS

	d: Decimal
	assign(inout d, mant)
	shift(inout d, exp-MANT_BITS)
	round_shortest(inout d, mant, exp)

	if neg {
		strings.write_byte(inout b, '-')
	}
	a := abs(val)
	if a != 0 && (a < 1e-6 || a >= 1e21) {
		write_e(inout b, d)
	} else {
		write_f(inout b, d)
	}
}

@(private)
write_f :: proc(inout b: strings.Builder, digs: Decimal) {
	// integer, padded with zeros when needed
	for i in 0..<digs.decimal_point {
		strings.write_byte(inout b, digs.digits[i] if i < digs.count else '0')
	}
	if digs.decimal_point <= 0 {
		strings.write_byte(inout b, '0')
	}

	// fractional part
	strings.write_byte(inout b, '.')
	for _ in digs.decimal_point..<0 {
		strings.write_byte(inout b, '0')
	}
	for i in max(digs.decimal_point, 0)..<digs.count {
		strings.write_byte(inout b, digs.digits[i])
	}
	if digs.decimal_point >= digs.count {
		strings.write_byte(inout b, '0')
	}
}

@(private)
write_e :: proc(inout b: strings.Builder, digs: Decimal) {
	strings.write_byte(inout b, digs.digits[0])
	if digs.count > 1 {
		strings.write_byte(inout b, '.')
		strings.write_bytes(inout b, digs.digits[1:digs.count])
	}
	strings.write_byte(inout b, 'e')
	exp := digs.decimal_point - 1
	strings.write_byte(inout b, '-' if exp < 0 else '+')
	exp = abs(exp)
	if exp >= 100 {
		strings.write_byte(inout b, '0'+u8(exp/100))
	}
	strings.write_byte(inout b, '0'+u8(exp/10%10)) // at least two digits
	strings.write_byte(inout b, '0'+u8(exp%10))
}

// Rounds the given decimal number to its shortest representation
@(private)
round_shortest :: proc(inout d: Decimal, mant: u64, exp: int) {
	if mant == 0 { // If mantissa is zero, the number is zero
		d.count = 0
		return
	}

	/*
		10^(dp-nd) > 2^(exp-mantbits)
		log2(10) * (dp-nd) > exp-mantbits
		log(2) >~ 0.332
		332*(dp-nd) >= 100*(exp-mantbits)
	 */
	minexp := BIAS + 1
	if exp > minexp && 332*(d.decimal_point-d.count) >= 100*(exp-MANT_BITS) {
		// Number is already its shortest
		return
	}

	upper: Decimal
	assign(inout upper, 2*mant+1)
	shift(inout upper, exp-MANT_BITS-1)

	mantlo: u64
	explo: int
	if mant > 1<<MANT_BITS || exp == minexp {
		mantlo = mant - 1
		explo = exp
	} else {
		mantlo = 2*mant - 1
		explo = exp - 1
	}
	lower: Decimal
	assign(inout lower, 2*mantlo+1)
	shift(inout lower, explo-MANT_BITS-1)

	inclusive := mant%2 == 0

	// upper_delta tells if rounding d up stays below upper, with 0 equal, 1 one unit above and 2 more
	upper_delta: u8
	for ui := 0;; ui += 1 {
		i := ui - upper.decimal_point + d.decimal_point
		if i >= d.count {
			break
		}
		li := ui - upper.decimal_point + lower.decimal_point
		l: u8 = '0' // lower digit
		if li >= 0 && li < lower.count {
			l = lower.digits[li]
		}
		m: u8 = '0' // middle digit
		if i >= 0 {
			m = d.digits[i]
		}
		u: u8 = '0' // upper digit
		if ui < upper.count {
			u = upper.digits[ui]
		}

		ok_round_down := l != m || inclusive && li+1 == lower.count

		switch {
		case upper_delta == 0 && m+1 < u:
			upper_delta = 2
		case upper_delta == 0 && m != u:
			upper_delta = 1
		case upper_delta == 1 && (m != '9' || u != '0'):
			upper_delta = 2
		}
		ok_round_up := upper_delta > 0 && (inclusive || upper_delta > 1 || ui+1 < upper.count)

		if ok_round_down && ok_round_up {
			round(inout d, i+1)
			return
		}
		if ok_round_down {
			round_down(inout d, i+1)
			return
		}
		if ok_round_up {
			round_up(inout d, i+1)
			return
		}
	}
}

// The largest i128 and u128, in halves.
@(private)
MAX_LOW :: u64(0xffff_ffff_ffff_ffff)
@(private)
MAX_HIGH_SIGNED :: u64(0x7fff_ffff_ffff_ffff)

// A whole number as JSON has it. What does not fit wraps to 64 bits, as upstream does. That reads into an i128, or a u128 if only
// that will do, and ignores the digits that go beyond.
parse_i64 :: proc(str: string) -> i64 {
	neg := str[0] == '-'
	digits := str[1:] if neg else str
	value, all := parse_low_half(digits, MAX_HIGH_SIGNED, neg)
	if neg {
		return i64(0 - value)
	}
	if !all {
		if larger, fits := parse_low_half(digits, MAX_LOW, false); fits {
			value = larger
		}
	}
	return i64(value)
}

// The lower half of a number of up to 128 bits, no larger than `max_high` and a lower half of ones, or one more than that. False if it was
// too large, then without the digits from there on.
@(private)
parse_low_half :: proc(digits: string, max_high: u64, one_more: bool) -> (value: u64, ok: bool) {
	high, low: u64
	for i in 0..<len(digits) {
		// (high, low)*10 + digit, in pieces of 32 bits
		a := (low&0xffff_ffff)*10 + u64(digits[i]-'0')
		b := (low>>32)*10 + a>>32
		new_low := b<<32 | a&0xffff_ffff
		if high > max(u64)/10 || high*10 > max(u64)-b>>32 {
			return low, false
		}
		new_high := high*10 + b>>32
		if new_high > max_high && !(one_more && new_high == max_high+1 && new_low == 0) {
			return low, false
		}
		high, low = new_high, new_low
	}
	return low, true
}
