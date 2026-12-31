/*
`Base64` encoding and decoding.

A secondary param can be used to supply a custom alphabet to `encode` and a matching decoding table to `decode`.

If none is supplied it just uses the standard Base64 alphabet.

By default `encode` emits padding. Encode options can omit it: with
`{.No_Padding}` the output is the canonical unpadded ("raw") form of
RFC 4648 section 3.2, and `encoded_len` reports the shorter length.

By default `decode` is lenient: it accepts padded and unpadded input and any
number of trailing padding characters (`"QQ====="` decodes to `A`), and it
doesn't check the trailing padding bits. Decode options can enable strict
(RFC 4648 section 3.5) canonical decoding: `{.Strict}` requires correct
padding and zero trailing bits, while `{.Strict, .No_Padding}` accepts only
canonical unpadded input, and `{.Strict, .Optional_Padding}` accepts either
(as Matrix's "Unpadded Base64" asks of decoders).
*/
package encoding_base64

// The options are structs of booleans here, since Safe Odin has no `bit_set`: `{.Strict}` reads `Decode_Options{strict = true}`.

@(rodata)
ENC_TABLE := [64]u8{
	'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H',
	'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P',
	'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X',
	'Y', 'Z', 'a', 'b', 'c', 'd', 'e', 'f',
	'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n',
	'o', 'p', 'q', 'r', 's', 't', 'u', 'v',
	'w', 'x', 'y', 'z', '0', '1', '2', '3',
	'4', '5', '6', '7', '8', '9', '+', '/',
}

// Encoding table for Base64url variant
@(rodata)
ENC_URL_TABLE := [64]u8{
	'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H',
	'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P',
	'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X',
	'Y', 'Z', 'a', 'b', 'c', 'd', 'e', 'f',
	'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n',
	'o', 'p', 'q', 'r', 's', 't', 'u', 'v',
	'w', 'x', 'y', 'z', '0', '1', '2', '3',
	'4', '5', '6', '7', '8', '9', '-', '_',
}

PADDING :: '='

@(rodata)
DEC_TABLE := [256]i8{
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, 62, -1, -1, -1, 63,
	52, 53, 54, 55, 56, 57, 58, 59,
	60, 61, -1, -1, -1, -1, -1, -1,
	-1, 0, 1, 2, 3, 4, 5, 6,
	7, 8, 9, 10, 11, 12, 13, 14,
	15, 16, 17, 18, 19, 20, 21, 22,
	23, 24, 25, -1, -1, -1, -1, -1,
	-1, 26, 27, 28, 29, 30, 31, 32,
	33, 34, 35, 36, 37, 38, 39, 40,
	41, 42, 43, 44, 45, 46, 47, 48,
	49, 50, 51, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
}

// Decoding table for Base64url variant
@(rodata)
DEC_URL_TABLE := [256]i8{
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, 62, -1, -1,
	52, 53, 54, 55, 56, 57, 58, 59,
	60, 61, -1, -1, -1, -1, -1, -1,
	-1, 0, 1, 2, 3, 4, 5, 6,
	7, 8, 9, 10, 11, 12, 13, 14,
	15, 16, 17, 18, 19, 20, 21, 22,
	23, 24, 25, -1, -1, -1, -1, 63,
	-1, 26, 27, 28, 29, 30, 31, 32,
	33, 34, 35, 36, 37, 38, 39, 40,
	41, 42, 43, 44, 45, 46, 47, 48,
	49, 50, 51, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
	-1, -1, -1, -1, -1, -1, -1, -1,
}

// Safe Odin has no `core:io`. These are the members of its `Error` that matter here; `write_full` below is its as well.
IO_Error :: enum {
	None,
	// EOF is the error returned by `read` when no more input is available
	EOF,
	// Unexpected_EOF means that EOF was encountered in the middle of reading a fixed-sized block of data
	Unexpected_EOF,
	// Short_Write means that a write accepted fewer bytes than requested but failed to return an explicit error
	Short_Write,
	// Invalid_Write means that a write returned an impossible count
	Invalid_Write,
	// Short_Buffer means that a read/write required a longer buffer than was provided
	Short_Buffer,
}

// There is no allocator's error in it: a failed allocation ends the program. Safe Odin has no `#shared_nil`, so a member
// that is `.None` would not be `nil`: only errors may be put in here.
Error :: union {
	IO_Error,
	Decode_Error,
}

Decode_Error :: enum {
	None,
	Invalid_Character,
	Invalid_Padding,
	Non_Canonical,
	Malformed_Quantum,
}

// Decode_Options selects optional validation performed by the decode routines.
Decode_Options :: struct {
	// Strict requires canonical input as described in RFC 4648 section 3.5:
	// trailing padding bits must be zero, padding must be exact, and padding
	// characters may only appear at the end.
	strict: bool,
	// No_Padding rejects the padding character, requiring unpadded input.
	no_padding: bool,
	// Optional_Padding accepts unpadded input as well as padded input. With
	// Strict, padding that is present must still be exact ("Zg" and "Zg=="
	// are accepted, "Zg=" is not). No_Padding takes precedence.
	optional_padding: bool,
}

// Encode_Options selects optional behavior of the encode routines.
Encode_Options :: struct {
	// No_Padding omits the padding character from the output (RFC 4648
	// section 3.2), producing the canonical unpadded ("raw") form.
	// Combine with ENC_URL_TABLE for unpadded base64url, as used by JOSE.
	no_padding: bool,
}

encode :: proc(data: []u8, ENC_TBL := ENC_TABLE, options := Encode_Options{}) -> String {
	out_length := encoded_len(data, options)

	out := make([dynamic]u8, out_length)
	encode_impl(inout out[:], data, ENC_TBL, options)

	return String(sink out)
}

encode_into_buf :: proc(inout dst: []u8, data: []u8, ENC_TBL := ENC_TABLE, options := Encode_Options{}) -> (encoded: []u8, err: Error) {
	out_length := encoded_len(data, options)
	if out_length == 0 {
		return
	}
	if len(dst) < out_length {
		return nil, IO_Error.Short_Buffer
	}

	encode_impl(inout dst[:out_length], data, ENC_TBL, options)
	return dst[:out_length], nil
}

// `io.Writer` is a pointer to anything and a procedure that knows what it is. Here the writer keeps its type, and `write`
// says how many bytes it took.
encode_into :: proc(inout w: $W, write: proc(inout w: W, p: []u8) -> (int, IO_Error), data: []u8, ENC_TBL := ENC_TABLE, options := Encode_Options{}) -> IO_Error {
	buf: [1024]u8
	for rest := data; len(rest) > 0; {
		n := min(len(rest), len(buf)/4*3)
		encoded, _ := encode_into_buf(inout buf[:], rest[:n], ENC_TBL, options)
		err := write_full(inout w, write, encoded)
		if err != .None {
			return err
		}
		rest = rest[n:]
	}
	return .None
}

// write_full writes until the entire contents of `buf` has been written to the writer or an error occurs.
@(private)
write_full :: proc(inout w: $W, write: proc(inout w: W, p: []u8) -> (int, IO_Error), buf: []u8) -> (err: IO_Error) {
	n: int
	for n < len(buf) && err == .None {
		nn: int
		nn, err = write(inout w, buf[n:])
		n += nn
		if nn <= 0 && err == .None {
			err = .Short_Write
		}
	}
	return
}

@(private)
encode_impl :: proc(inout dst: []u8, data: []u8, ENC_TBL: [64]u8, options: Encode_Options) {
	length := len(data)
	at: int // where the next block goes

	// c0, c1, c2 are the group's input bytes; -1 marks a missing byte, which
	// is how a partial (final) group is identified.
	c0, c1, c2, block, write: int
	for i := 0; i < length; i += 3 {
		c0, c1, c2 = int(data[i]), -1, -1

		if i+1 < length { c1 = int(data[i+1]) }
		if i+2 < length { c2 = int(data[i+2]) }

		// Pack the group into a 24-bit value, most significant input
		// byte first; missing bytes contribute zero bits, as RFC 4648
		// section 4 requires.
		block = (c0 << 16) | (max(c1, 0) << 8) | max(c2, 0)

		// Characters the final block carries once padding is dropped:
		// four for a full group, two (one input byte) or three (two
		// input bytes) for a partial one.
		emit := 4
		if c1 == -1 {
			emit = 2
		} else if c2 == -1 {
			emit = 3
		}

		// Padded output still writes a full four-character block, with
		// PADDING where the group ran out of input bytes.
		write = emit
		if !options.no_padding {
			write = 4
		}

		// The output characters, most significant six bits first;
		// PADDING replaces the characters a partial group lacks.
		dst[at+0] = ENC_TBL[block>>18&63]
		dst[at+1] = ENC_TBL[block>>12&63]
		if write > 2 {
			dst[at+2] = c1 == -1 ? PADDING : ENC_TBL[block>>6&63]
			if write > 3 {
				dst[at+3] = c2 == -1 ? PADDING : ENC_TBL[block&63]
			}
		}
		at += write
	}
}

encoded_len :: proc(data: []u8, options := Encode_Options{}) -> int {
	length := len(data)
	if length > max(int)/4*3 {
		return max(int)
	}

	n := length / 3 * 4
	switch length % 3 {
	case 1: n += 2 if options.no_padding else 4
	case 2: n += 3 if options.no_padding else 4
	}
	return n
}

@(private)
validate_strict_decode :: proc(data: string, dec_tbl: [256]i8, options: Decode_Options) -> Decode_Error {
	if !options.strict && !options.no_padding && !options.optional_padding {
		return .None
	}

	n := len(data)
	if n == 0 {
		return .None
	}

	si := n
	pad: int
	if options.no_padding {
		for i in 0..<n {
			if data[i] == PADDING {
				return .Invalid_Padding
			}
		}
	} else {
		for si > 0 && data[si-1] == PADDING {
			si -= 1
			pad += 1
		}
		for j in 0..<si {
			if data[j] == PADDING {
				// Interior padding, e.g. QQ=Q
				return .Invalid_Padding
			}
		}
	}

	// `si` is the amount of meaningful data, excluding trailing padding.

	// Number of non-padding characters in the last quantum (e.g. 2 for "QQ==", 3 for "QUI=").
	rem := si % 4
	if rem == 1 {
		// "QUJDQ"  ||  "QUJDQ==="
		//  -> unsalvageable (this is not just missing padding or non-canonical).
		return .Malformed_Quantum
	}

	if options.strict {
		if !options.no_padding && !(options.optional_padding && pad == 0) {
			if n%4 != 0 {
				// "QQ"  ||  "QUI"
				//  -> MUST be "QQ=="  ||  "QUI="
				return .Invalid_Padding
			}

			switch rem {
			case 0:
				if pad != 0 {
					// "QUJD="  ||  "QUJD=="
					//  -> MUST be "QUJD"
					return .Invalid_Padding
				}
			case 2:
				if pad != 2 {
					// "QQ"  ||  "QQ="
					//  -> MUST be "QQ=="
					return .Invalid_Padding
				}
			case 3:
				if pad != 1 {
					// "QUI"  ||  "QUI=="
					//  -> MUST be "QUI="
					return .Invalid_Padding
				}
			case:
				panic("unreachable")
			}
		}

		switch rem {
		case 2:
			c := dec_tbl[data[si-1]]
			if c < 0 {
				return .Invalid_Character
			}
			if (c & 0x0f) != 0 {
				// In the last quantum, the second encoded character would decode into
				// non-zero bits in the second decoded byte, which is beyond the decoded range.
				return .Non_Canonical
			}
		case 3:
			c := dec_tbl[data[si-1]]
			if c < 0 {
				return .Invalid_Character
			}
			if (c & 0x03) != 0 {
				// In the last quantum, the third encoded character would decode into
				// non-zero bits in the third decoded byte, which is beyond the decoded range.
				return .Non_Canonical
			}
		}
	}

	return .None
}

@(private)
Decode_Info :: struct {
	out_length: int,
	trimmed_in: string,
}

@(private)
decode_analyze :: proc(data: string, DEC_TBL: [256]i8, options: Decode_Options) -> (info: Decode_Info, err: Decode_Error) {
	err = validate_strict_decode(data, DEC_TBL, options)
	if err != .None {
		return
	}

	// Calculate trimmed input length based on stripped trailing padding.
	length_in := len(data)
	for length_in > 0 && data[length_in-1] == PADDING {
		length_in -= 1
	}

	quanta := length_in >> 2
	rem_in := length_in & 3
	rem_out: int
	switch rem_in {
	case 0:
	case 1:
		err = .Malformed_Quantum
		return
	case 2: rem_out = 1
	case 3: rem_out = 2
	case:   panic("unreachable")
	}

	info = Decode_Info{
		out_length = quanta*3+rem_out,
		trimmed_in = data[:length_in],
	}
	return
}

decode :: proc(data: string, DEC_TBL := DEC_TABLE, options := Decode_Options{}) -> (decoded: [dynamic]u8, err: Error) {
	decode_info, analyze_err := decode_analyze(data, DEC_TBL, options)
	if analyze_err != .None {
		return nil, analyze_err
	}

	if decode_info.out_length == 0 {
		return nil, nil
	}

	buf := make([dynamic]u8, decode_info.out_length)

	_, impl_err := decode_impl(inout buf[:], decode_info.trimmed_in, DEC_TBL)
	if impl_err != .None {
		return nil, impl_err
	}

	return buf, nil
}

decode_into_buf :: proc(inout dst: []u8, data: string, DEC_TBL := DEC_TABLE, options := Decode_Options{}) -> (decoded: []u8, err: Error) {
	decode_info, analyze_err := decode_analyze(data, DEC_TBL, options)
	if analyze_err != .None {
		return nil, analyze_err
	}

	if decode_info.out_length == 0 {
		return
	}
	if len(dst) < decode_info.out_length {
		return nil, IO_Error.Short_Buffer
	}

	impl_err: Decode_Error
	decoded, impl_err = decode_impl(inout dst, decode_info.trimmed_in, DEC_TBL)
	if impl_err != .None {
		return nil, impl_err
	}
	return
}

decode_into :: proc(inout w: $W, write: proc(inout w: W, p: []u8) -> (int, IO_Error), data: string, DEC_TBL := DEC_TABLE, options := Decode_Options{}) -> Error {
	decode_info, analyze_err := decode_analyze(data, DEC_TBL, options)
	if analyze_err != .None {
		return analyze_err
	}

	buf: [1024]u8
	for rest := decode_info.trimmed_in; len(rest) > 0; {
		n := min(len(rest), len(buf)/3*4)
		decoded, impl_err := decode_impl(inout buf[:], rest[:n], DEC_TBL)
		if impl_err != .None {
			return impl_err
		}
		write_err := write_full(inout w, write, decoded)
		if write_err != .None {
			return write_err
		}
		rest = rest[n:]
	}
	return nil
}

@(private)
decode_impl :: proc(inout dst: []u8, data: string, DEC_TBL: [256]i8) -> ([]u8, Decode_Error) {
	dst_cursor: int

	// Note: decode_analyze handles removing padding.

	c0, c1, c2, c3: int
	d0, d1, d2, d3: i8
	b0, b1, b2: int
	i: int
	for ; i+4 <= len(data); i += 4 {
		d0 = DEC_TBL[data[i]]
		d1 = DEC_TBL[data[i+1]]
		d2 = DEC_TBL[data[i+2]]
		d3 = DEC_TBL[data[i+3]]

		if (d0|d1|d2|d3) & ~i8(0x3f) != 0 {
			// To be consistent with validate_strict_decode, this will return
			// Invalid_Padding if the input string contains invalid padding
			// characters, but would otherwise be valid.
			if (data[i+0] == PADDING || d0 & ~i8(0x3f) == 0) &&
				(data[i+1] == PADDING || d1 & ~i8(0x3f) == 0) &&
				(data[i+2] == PADDING || d2 & ~i8(0x3f) == 0) &&
				(data[i+3] == PADDING || d3 & ~i8(0x3f) == 0) {
				return nil, .Invalid_Padding
			} else {
				return nil, .Invalid_Character
			}
		}

		c0, c1, c2, c3 = int(d0), int(d1), int(d2), int(d3)

		b0 = (c0 << 2) | (c1 >> 4)
		b1 = (c1 << 4) | (c2 >> 2)
		b2 = (c2 << 6) | c3

		dst[dst_cursor+0] = u8(b0)
		dst[dst_cursor+1] = u8(b1)
		dst[dst_cursor+2] = u8(b2)
		dst_cursor += 3
	}

	rest_in := len(data) - i
	if rest_in > 0 {
		d0 = DEC_TBL[data[i+0]]
		d1 = DEC_TBL[data[i+1]]
		d2 = DEC_TBL[data[i+2]] if rest_in >= 3 else 0

		if (d0|d1|d2) & ~i8(0x3f) != 0 {
			// To be consistent with validate_strict_decode, this will return
			// Invalid_Padding if the input string contains invalid padding
			// characters, but would otherwise be valid.
			if ((data[i+0] == PADDING || d0 & ~i8(0x3f) == 0)) &&
				((data[i+1] == PADDING || d1 & ~i8(0x3f) == 0)) &&
				(rest_in < 3 || (data[i+2] == PADDING || d2 & ~i8(0x3f) == 0)) {
				return nil, .Invalid_Padding
			} else {
				return nil, .Invalid_Character
			}
		}

		c0, c1, c2 = int(d0), int(d1), int(d2)

		b0 = (c0 << 2) | (c1 >> 4)
		b1 = (c1 << 4) | (c2 >> 2)

		switch rest_in {
		case 2:
			dst[dst_cursor+0] = u8(b0)
			dst_cursor += 1
		case 3:
			dst[dst_cursor+0] = u8(b0)
			dst[dst_cursor+1] = u8(b1)
			dst_cursor += 2
		}
	}

	return dst[:dst_cursor], .None
}

// The length `decode` returns for `data` with the same table and options.
// Not every character is checked, so it can succeed where `decode` fails:
// "!!!!" gives 3.
decoded_len :: proc(data: string, DEC_TBL := DEC_TABLE, options := Decode_Options{}) -> (n: int, err: Decode_Error) {
	info, analyze_err := decode_analyze(data, DEC_TBL, options)
	if analyze_err != .None {
		return 0, analyze_err
	}
	n = info.out_length
	return
}
