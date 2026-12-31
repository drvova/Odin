package sema

import "std:fmt"
import "std:strings"
import "tree"

@(private)
check_literal :: proc(inout c: Checker, n: Node_Id, x: tree.Basic_Lit) -> Expr {
	e := bad(c, n)
	text := x.text
	switch x.kind {
	case .Integer:
		v, ok := w_parse(text)
		if !ok {
			err(inout c, n, "E0308", "integer literal is too large", "does not fit any integer type")
			return e
		}
		e.kind, e.type, e.int_val = .Const_Int, T_UNTYPED_INT, v
	case .Float:
		digits, _ := strings.replace_all(text, "_", "")
		v, ok := parse_float_literal(digits)
		if !ok {
			err(inout c, n, "E0308", "malformed float literal")
			return e
		}
		e.kind, e.type, e.flt_val = .Const_Float, T_UNTYPED_FLOAT, v
	case .Rune:
		s, ok := text[1:len(text)-1], true
		r, size := 0, 0
		if len(s) > 2 && s[0] == '\\' {
			// A numeric escape is the code point itself, not a byte of its encoding.
			r, size, ok = numeric_escape(s)
			ok = ok && r <= 0x10ffff && (r < 0xd800 || r > 0xdfff)
		} else {
			s, ok = unescape(s)
			first, length := strings.decode_rune(s)
			r, size = int(first), length
		}
		if !ok || size == 0 || size != len(s) {
			err(inout c, n, "E0308", "malformed rune literal")
			return e
		}
		e.kind, e.type, e.int_val = .Const_Int, T_UNTYPED_RUNE, wide(r)
	case .String:
		s, ok := text[1:len(text)-1], true
		if text[0] == '"' { s, ok = unescape(s) }
		if !ok {
			err(inout c, n, "E0308", "malformed string literal", "invalid escape sequence")
			return e
		}
		e.kind, e.type, e.str_val = .Const_String, T_STRING, s
	case .Imaginary: unsupported(inout c, n, "this literal")
	}
	return e
}

@(private="file")
parse_float_literal :: proc(text: string) -> (v: f64, ok: bool) {
	if strings.has_prefix(text, "0h") {
		bits, valid := parse_digits(text[2:], 16)
		if !valid { return 0, false }
		switch len(text) - 2 {
		case 4:  return float_of_bits(bits, 5, 10), true
		case 8:  return float_of_bits(bits, 8, 23), true
		case 16: return float_of_bits(bits, 11, 52), true
		}
		return 0, false
	}
	value, valid := fmt.parse_float(text)
	return value, valid && !is_inf(value)
}

// The number that an IEEE 754 format with so many bits of exponent and mantissa stores as `bits`.
@(private="file")
float_of_bits :: proc(bits: u64, exponent_bits, mantissa_bits: int) -> f64 {
	mantissa := bits & (u64(1)<<uint(mantissa_bits) - 1)
	most := 1<<uint(exponent_bits) - 1
	exponent := int(bits>>uint(mantissa_bits)) & most
	v := f64(mantissa)
	if exponent == most {
		infinite := MAX_F64
		infinite *= 2
		v = infinite if mantissa == 0 else infinite-infinite
	} else {
		if exponent > 0 { v += f64(u64(1) << uint(mantissa_bits)) }
		// Every step but the last ones into the subnormal numbers is exact, and these lose nothing either.
		shift := max(exponent, 1) - most/2 - mantissa_bits
		for _ in 0..<shift { v *= 2 }
		for _ in shift..<0 { v /= 2 }
	}
	return -v if bits>>uint(exponent_bits+mantissa_bits) != 0 else v
}

@(private="file")
parse_digits :: proc(s: string, base: u64) -> (v: u64, ok: bool) {
	n := u64(0)
	for i in 0..<len(s) {
		d := u64(99)
		switch s[i] {
		case '0'..='9': d = u64(s[i] - '0')
		case 'a'..='f': d = u64(s[i]-'a') + 10
		case 'A'..='F': d = u64(s[i]-'A') + 10
		}
		if d >= base { return 0, false }
		n = n*base + d
	}
	return n, len(s) > 0
}

@(private="file") MAX_F64 :: 1.7976931348623157e308

@(private) is_nan :: proc(v: f64) -> bool { return !(v <= 0) && !(v >= 0) }
@(private) is_inf :: proc(v: f64) -> bool { return abs(v) > MAX_F64 }

// Reads `\xhh`, `\uhhhh`, `\Uhhhhhhhh` or `\ooo` at the start of `s`.
@(private)
numeric_escape :: proc(s: string) -> (r: int, size: int, ok: bool) {
	first, digits, base := 2, 0, 16
	switch s[1] if len(s) > 1 else 0 {
	case 'x':       digits = 2
	case 'u':       digits = 4
	case 'U':       digits = 8
	case '0'..='7': first, digits, base = 1, 3, 8
	case:           return 0, 0, false
	}
	if len(s) < first+digits { return 0, 0, false }
	v, valid := parse_digits(s[first:first+digits], u64(base))
	return int(v), first+digits, valid && (base == 16 || v <= 255)
}

@(private)
unescape :: proc(s: string) -> (out: string, ok: bool) {
	if strings.index_byte(s, '\\') < 0 { return s, true }
	b: strings.Builder
	for i := 0; i < len(s); i += 1 {
		if s[i] != '\\' {
			strings.write_byte(inout b, s[i])
			continue
		}
		i += 1
		if i >= len(s) { return "", false }
		switch s[i] {
		case 'n':             strings.write_byte(inout b, '\n')
		case 't':             strings.write_byte(inout b, '\t')
		case 'r':             strings.write_byte(inout b, '\r')
		case 'a':             strings.write_byte(inout b, 7)
		case 'b':             strings.write_byte(inout b, 8)
		case 'f':             strings.write_byte(inout b, 12)
		case 'v':             strings.write_byte(inout b, 11)
		case 'e':             strings.write_byte(inout b, 27)
		case '\\', '"', '\'': strings.write_byte(inout b, s[i])
		case:
			r, size, valid := numeric_escape(s[i-1:])
			if !valid { return "", false }
			if s[i] == 'u' || s[i] == 'U' { strings.write_rune(inout b, rune(r)) } else { strings.write_byte(inout b, u8(r)) }
			i += size - 2
		}
	}
	return strings.leak(strings.finish(sink b)), true
}

int_range :: proc(c: Checker, t: Type_Id) -> (lo, hi: Wide) {
	one, bits := wide(1), c.types.all[t].bits
	if c.types.all[t].signed { return w_neg(w_shl(one, bits-1)), w_sub(w_shl(one, bits-1), one) }
	return Wide{}, w_sub(w_shl(one, bits), one)
}

@(private)
fits :: proc(c: Checker, v: Wide, t: Type_Id) -> bool {
	lo, hi := int_range(c, t)
	return w_cmp(v, lo) >= 0 && w_cmp(v, hi) <= 0
}
