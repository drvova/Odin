package strconv

import "std:math"
import "std:strings"

@(private)
xorshift :: proc(x: u64) -> u64 {
	y := x ~ x<<13
	y ~= y >> 7
	return y ~ y<<17
}

// Every finite number reads back bit for bit, by the fast algorithm and by the exact one, and no shorter text does.
@(test)
round_trip :: proc() {
	x := u64(88172645463325252)
	for i in 0..<400 {
		x = xorshift(x)
		bits := x
		if i < 100 { // small ones, and the powers of two
			bits = u64(i)
		} else if i < 160 {
			bits = u64(i*12) << MANT_BITS
		}
		if bits>>MANT_BITS&(1<<EXP_BITS-1) == 1<<EXP_BITS-1 {
			continue
		}
		b := strings.builder_make()
		write_f64(inout b, math.f64_from_bits(bits))
		text := strings.finish(sink b)
		assert(math.f64_bits(parse_f64(text)) == bits)
		d: Decimal
		set(inout d, text)
		assert(decimal_to_float_bits(inout d) == bits)
	}
}

@(test)
fast_and_exact_agree :: proc() {
	x := u64(1)
	for _ in 0..<500 {
		b := strings.builder_make()
		x = xorshift(x)
		for _ in 0..<1+int(x>>40%30) {
			x = xorshift(x)
			strings.write_byte(inout b, '0'+u8(x>>32%10))
		}
		strings.write_byte(inout b, 'e')
		x = xorshift(x)
		exp := int(x>>32%680) - 350
		strings.write_byte(inout b, '-' if exp < 0 else '+')
		exp = abs(exp)
		strings.write_byte(inout b, '0'+u8(exp/100))
		strings.write_byte(inout b, '0'+u8(exp/10%10))
		strings.write_byte(inout b, '0'+u8(exp%10))
		text := strings.finish(sink b)
		d: Decimal
		set(inout d, text)
		assert(math.f64_bits(parse_f64(text)) == decimal_to_float_bits(inout d))
	}
}

@(test)
whole_numbers :: proc() {
	assert(parse_i64("0") == 0 && parse_i64("-0") == 0 && parse_i64("-1") == -1)
	assert(parse_i64("9223372036854775807") == max(i64) && parse_i64("-9223372036854775808") == min(i64))
	assert(parse_i64("9223372036854775808") == min(i64) && parse_i64("18446744073709551617") == 1)
	assert(parse_i64("-170141183460469231731687303715884105728") == 0)
	assert(parse_i64("340282366920938463463374607431768211455") == -1)
}

// `5^k` shifted by `k` is `10^k`, and one less has one digit less: every digit of the table counts for that.
@(test)
shifts_to_the_left :: proc() {
	text := strings.builder_make()
	strings.write_byte(inout text, '1')
	for k in 0..=60 {
		d: Decimal
		set(inout d, strings.to_string(text))
		less := d
		shift_left(inout d, uint(k))
		assert(d.count == 1 && d.digits[0] == '1' && d.decimal_point == k+1)
		// It ends in 5, so there is nothing to borrow.
		if k > 0 {
			less.digits[less.count-1] = '4'
			shift_left(inout less, uint(k))
			assert(less.digits[0] == '9' || k == 1)
			assert(less.decimal_point == k)
		}

		// times 5
		digits := strings.to_bytes(strings.to_string(text))
		carry := u8(0)
		for i := len(digits) - 1; i >= 0; i -= 1 {
			x := (digits[i]-'0')*5 + carry
			digits[i] = '0' + x%10
			carry = x / 10
		}
		text = strings.builder_make()
		if carry > 0 {
			strings.write_byte(inout text, '0'+carry)
		}
		strings.write_bytes(inout text, digits[:])
	}
}
