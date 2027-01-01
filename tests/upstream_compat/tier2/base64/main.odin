// Base64: what upstream tests, every short input over a few telling characters with its exact error, and longer noise.
package main

import "core:fmt"
import "base64"

// Many results in one number. It is an array because a slice of it can be handed on by who got one, in the text of
// both languages.
Digest :: [1]u64

add :: proc(inout d: []u64, x: u64) {
	d[0] = (d[0] ~ x) * 0x100000001b3
	d[0] ~= d[0] >> 29
}

add_bytes :: proc(inout d: []u64, bytes: []u8) {
	add(inout d[:], u64(len(bytes)))
	for x in bytes {
		add(inout d[:], u64(x))
	}
}

random :: proc(inout state: []u32) -> u32 {
	state[0] ~= state[0] << 13
	state[0] ~= state[0] >> 17
	state[0] ~= state[0] << 5
	return state[0] >> 7
}

// --- options and errors in one character

STRICT   :: 1
RAW      :: 2 // No_Padding
OPTIONAL :: 4 // Optional_Padding

decode_options :: proc(mask: int) -> base64.Decode_Options {
	return base64.Decode_Options{strict = mask&STRICT != 0, no_padding = mask&RAW != 0, optional_padding = mask&OPTIONAL != 0}
}

encode_options :: proc(raw: bool) -> base64.Encode_Options { return base64.Encode_Options{no_padding = raw} }

enc_table :: proc(url: bool) -> [64]u8 { return base64.ENC_URL_TABLE if url else base64.ENC_TABLE }
dec_table :: proc(url: bool) -> [256]i8 { return base64.DEC_URL_TABLE if url else base64.DEC_TABLE }

decode_code :: proc(err: base64.Decode_Error) -> u8 {
	switch err {
	case .None: return '.'
	case .Invalid_Character: return 'C'
	case .Invalid_Padding:   return 'P'
	case .Non_Canonical:     return 'N'
	case .Malformed_Quantum: return 'M'
	}
	return '?'
}

io_code :: proc(err: base64.IO_Error) -> u8 {
	#partial switch err {
	case .None:           return '.'
	case .Short_Buffer:   return 'S'
	case .Short_Write:    return 'W'
	case .Unexpected_EOF: return 'E'
	case .EOF:            return 'e'
	case .Invalid_Write:  return 'I'
	}
	return '?'
}

code :: proc(err: base64.Error) -> u8 {
	if err == nil {
		return '.'
	}
	switch e in err {
	case base64.IO_Error:     return io_code(e)
	case base64.Decode_Error: return decode_code(e)
	}
	return '?'
}

// --- a writer that can take little at a time, and fail

Sink :: struct {
	out:   [dynamic]u8,
	calls: int,
	step:  int,             // the most it takes at once, if not 0
	room:  int,             // after that many bytes it fails, if not 0
	stuck: bool,            // takes nothing, and does not say why
	lie:   int,             // what it adds to the count it returns
	err:   base64.IO_Error, // what it says although it took everything
}

sink_write :: proc(inout w: Sink, p: []u8) -> (int, base64.IO_Error) {
	w.calls += 1
	if w.stuck {
		return 0, .None
	}
	n := len(p)
	if w.step != 0 {
		n = min(n, w.step)
	}
	if w.room != 0 {
		n = min(n, w.room-len(w.out))
	}
	for x in p[:n] {
		append(inout w.out, x)
	}
	if n < len(p) && w.room != 0 && len(w.out) == w.room {
		return n, .Unexpected_EOF
	}
	return n+w.lie, w.err
}

// --- helpers

bytes_of :: proc(text: string) -> [dynamic]u8 {
	data: [dynamic]u8
	for i in 0..<len(text) {
		append(inout data, text[i])
	}
	return data
}

same :: proc(a, b: []u8) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i in 0..<len(a) {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

same_text :: proc(bytes: []u8, text: string) -> bool {
	if len(bytes) != len(text) {
		return false
	}
	for i in 0..<len(bytes) {
		if bytes[i] != text[i] {
			return false
		}
	}
	return true
}

without_padding :: proc(text: string) -> string {
	n := len(text)
	for n > 0 && text[n-1] == base64.PADDING {
		n -= 1
	}
	return text[:n]
}

pattern :: proc(n, factor, first: int) -> [dynamic]u8 {
	data: [dynamic]u8
	for i in 0..<n {
		append(inout data, u8(i*factor+first))
	}
	return data
}

print_hex :: proc(bytes: []u8) {
	for x in bytes {
		fmt.printf("%02x", x)
	}
}

// --- upstream's tests

expect :: proc(inout v: []int, ok: bool) {
	v[0] += 1
	if !ok {
		v[1] += 1
		fmt.println("FAILED: number", v[0])
	}
}

Test :: struct { vector, base64: string }

@(rodata)
TESTS := [7]Test{
	{"", ""},
	{"f", "Zg=="},
	{"fo", "Zm8="},
	{"foo", "Zm9v"},
	{"foob", "Zm9vYg=="},
	{"fooba", "Zm9vYmE="},
	{"foobar", "Zm9vYmFy"},
}

// RFC 4648 section 9, "Wikipedia examples" and the bigtest, via Go's encoding/base64 tests.
@(rodata)
GO_TESTS := [11]Test{
	{"\x14\xFB\x9C\x03\xD9\x7E", "FPucA9l+"},
	{"\x14\xFB\x9C\x03\xD9", "FPucA9k="},
	{"\x14\xFB\x9C\x03", "FPucAw=="},
	{"sure.", "c3VyZS4="},
	{"sure", "c3VyZQ=="},
	{"sur", "c3Vy"},
	{"su", "c3U="},
	{"leasure.", "bGVhc3VyZS4="},
	{"easure.", "ZWFzdXJlLg=="},
	{"asure.", "YXN1cmUu"},
	{"Twas brillig, and the slithy toves", "VHdhcyBicmlsbGlnLCBhbmQgdGhlIHNsaXRoeSB0b3Zlcw=="},
}

Case :: struct {
	src:     string,
	options: int,
	err:     u8, // the character for it
	exp:     string,
}

@(rodata)
CASES := [66]Case{
	// strict_known
	{"", STRICT, '.', ""},
	{"", STRICT|RAW, '.', ""},
	{"Zg==", STRICT, '.', "f"},
	{"Zm8=", STRICT, '.', "fo"},
	{"Zm9v", STRICT, '.', "foo"},
	{"Zm9vYg==", STRICT, '.', "foob"},
	{"Zm9vYmE=", STRICT, '.', "fooba"},
	{"Zm9vYmFy", STRICT, '.', "foobar"},
	{"Zg", STRICT|RAW, '.', "f"},
	{"Zm8", STRICT|RAW, '.', "fo"},
	{"Zm9v", STRICT|RAW, '.', "foo"},
	{"Zm9vYg", STRICT|RAW, '.', "foob"},
	{"Zm9vYmE", STRICT|RAW, '.', "fooba"},
	{"Zm9vYmFy", STRICT|RAW, '.', "foobar"},
	{"", STRICT|OPTIONAL, '.', ""},
	{"Zg", STRICT|OPTIONAL, '.', "f"},
	{"Zg==", STRICT|OPTIONAL, '.', "f"},
	{"Zm8", STRICT|OPTIONAL, '.', "fo"},
	{"Zm8=", STRICT|OPTIONAL, '.', "fo"},
	{"Zm9vYmFy", STRICT|OPTIONAL, '.', "foobar"},
	{"Zg=", OPTIONAL, '.', "f"},
	// strict_reject
	{"A", STRICT, 'M', ""},
	{"AA", STRICT, 'P', ""},
	{"Zg", STRICT, 'P', ""},
	{"Zm8", STRICT, 'P', ""},
	{"Zg=", STRICT, 'P', ""},
	{"Zg===", STRICT, 'P', ""},
	{"=Zg=", STRICT, 'P', ""},
	{"Zm=8", STRICT, 'P', ""},
	{"AAAAAA=", STRICT, 'P', ""},
	{"Zh==", STRICT, 'N', ""},
	{"QR==", STRICT, 'N', ""},
	{"WvLTlMrX9NpYDQlEIFlnDB==", STRICT, 'N', ""},
	{"Zg==", STRICT|RAW, 'P', ""},
	{"Zm8=", STRICT|RAW, 'P', ""},
	{"Z", STRICT|RAW, 'M', ""},
	{"QR", STRICT|RAW, 'N', ""},
	{"Zg=", STRICT|OPTIONAL, 'P', ""},
	{"Zg===", STRICT|OPTIONAL, 'P', ""},
	{"Zm8==", STRICT|OPTIONAL, 'P', ""},
	{"Zm9v=", STRICT|OPTIONAL, 'P', ""},
	{"Zm=8", STRICT|OPTIONAL, 'P', ""},
	{"Z", STRICT|OPTIONAL, 'M', ""},
	{"QR", STRICT|OPTIONAL, 'N', ""},
	{"QR==", STRICT|OPTIONAL, 'N', ""},
	{"Zg==", STRICT|RAW|OPTIONAL, 'P', ""},
	{"!!!!", STRICT, 'C', ""},
	{"Zm9!", STRICT, 'C', ""},
	// decoding_failure, strict_trailing_bits, strict_is_optional, reject_*_malformed_quantum, invalid_padding_error_*
	{"!#$%", 0, 'C', ""},
	{"WvLTlMrX9NpYDQlEIFlnDA==", STRICT, '.', "\x5a\xf2\xd3\x94\xca\xd7\xf4\xda\x58\x0d\x09\x44\x20\x59\x67\x0c"},
	{"Zg", 0, '.', "f"},
	{"Zh==", 0, '.', "f"},
	{"Q===", 0, 'M', ""},
	{"Q===", STRICT, 'M', ""},
	{"QUJDQ===", 0, 'M', ""},
	{"QUJDQ===", STRICT, 'M', ""},
	{"A=AA", 0, 'P', ""},
	{"A=AA", STRICT, 'P', ""},
	{"QUJDA=A", 0, 'P', ""},
	{"QUJDA=A", STRICT, 'P', ""},
	// upstream leaves open which error these give, so here it is what it gives
	{"Q===QUJD", 0, 'P', ""},
	{"Q===QUJD", STRICT, 'P', ""},
	{"Pj4-", STRICT|RAW, 'C', ""},
	{"c3VyZQ\n==", 0, 'C', ""},
	{"c3VyZQ=\n=", 0, 'C', ""},
	{"c3V\ryZ\rQ==", 0, 'C', ""},
}

// newline_rejected_strict asserts only that they are.
@(rodata)
NEWLINES := [11]string{
	"c3VyZQ==\r",
	"c3VyZQ==\n",
	"c3VyZQ==\r\n",
	"c3VyZ\r\nQ==",
	"c3V\ryZ\nQ==",
	"c3V\nyZ\rQ==",
	"c3VyZ\nQ==",
	"c3VyZQ\n==",
	"c3VyZQ=\n=",
	"c3VyZQ=\r\n\r\n=",
	"c3V\ryZ\rQ==",
}

test_vectors :: proc(inout v: []int) {
	for i in 0..<len(TESTS)+len(GO_TESTS) {
		test := TESTS[i] if i < len(TESTS) else GO_TESTS[i-len(TESTS)]
		data := bytes_of(test.vector)
		for variant in 0..<4 {
			url, raw := variant&1 != 0, variant&2 != 0
			expected := bytes_of(without_padding(test.base64) if raw else test.base64)
			for j in 0..<len(expected) {
				if url && expected[j] == '+' {
					expected[j] = '-'
				} else if url && expected[j] == '/' {
					expected[j] = '_'
				}
			}
			encoded := base64.encode(data[:], enc_table(url), encode_options(raw))
			fmt.println(encoded)
			expect(inout v[:], same_text(expected[:], encoded))
			expect(inout v[:], base64.encoded_len(data[:], encode_options(raw)) == len(expected))
			decoded, err := base64.decode(string(expected[:]), dec_table(url), decode_options(STRICT|RAW if raw else STRICT))
			expect(inout v[:], err == nil && same(decoded[:], data[:]))
		}
		plain := base64.encode(data[:])
		expect(inout v[:], same_text(data[:], test.vector) && plain == test.base64)
		decoded, err := base64.decode(test.base64)
		expect(inout v[:], err == nil && same(decoded[:], data[:]))
	}
}

test_cases :: proc(inout v: []int) {
	for i in 0..<len(CASES) {
		c := CASES[i]
		decoded, err := base64.decode(c.src, options = decode_options(c.options))
		expect(inout v[:], code(err) == c.err && same_text(decoded[:], c.exp))
	}
	for text in NEWLINES {
		decoded, err := base64.decode(text, options = decode_options(STRICT))
		expect(inout v[:], err != nil && len(decoded) == 0)
		_, lenient := base64.decode(text)
		expect(inout v[:], lenient != nil)
	}

	// base64url
	plain := [3]u8{'>', '>', '>'}
	expect(inout v[:], base64.encode(plain[:], base64.ENC_URL_TABLE) == "Pj4-")
	expect(inout v[:], base64.encode(plain[:], base64.ENC_URL_TABLE, encode_options(true)) == "Pj4-")
	a, a_err := base64.decode("Pj4-", base64.DEC_URL_TABLE)
	expect(inout v[:], a_err == nil && same(a[:], plain[:]))
	b, b_err := base64.decode("Pj4-", base64.DEC_URL_TABLE, decode_options(STRICT|RAW))
	expect(inout v[:], b_err == nil && same(b[:], plain[:]))
	high := [2]u8{0xFB, 0xEF}
	expect(inout v[:], base64.encode(high[:], base64.ENC_URL_TABLE, encode_options(true)) == "--8")
	c, c_err := base64.decode("--8=", base64.DEC_URL_TABLE, decode_options(STRICT))
	expect(inout v[:], c_err == nil && same(c[:], high[:]))

	// lenient_ignore_excess_padding
	bases := [4]Test{{"", ""}, {"A", "QQ"}, {"AB", "QUI"}, {"ABC", "QUJD"}}
	for base in bases {
		text := bytes_of(base.base64)
		for _ in 1..=8 {
			append(inout text, '=')
			decoded, err := base64.decode(string(text[:]))
			expect(inout v[:], err == nil && same_text(decoded[:], base.vector))
		}
	}
}

test_tables :: proc(inout v: []int) {
	symbols := [2]string{
		"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/",
		"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_",
	}
	for i in 0..<2 {
		enc, dec := enc_table(i == 1), dec_table(i == 1)
		expect(inout v[:], same_text(enc[:], symbols[i]))
		for c in 0..<256 {
			want := -1
			for j in 0..<64 {
				if int(symbols[i][j]) == c {
					want = j
				}
			}
			expect(inout v[:], int(dec[c]) == want)
		}
	}
}

test_roundtrip :: proc(inout v: []int) {
	values := pattern(1024, 1, 0)
	for n in 0..=len(values) {
		data := values[:n]
		for i in 0..<2 {
			url := i == 1
			padded := base64.encode(data, enc_table(url))
			raw := base64.encode(data, enc_table(url), encode_options(true))
			expect(inout v[:], raw == without_padding(padded) && base64.encoded_len(data, encode_options(true)) == len(raw))
			a, a_err := base64.decode(padded, dec_table(url), decode_options(STRICT))
			expect(inout v[:], a_err == nil && same(a[:], data))
			b, b_err := base64.decode(raw, dec_table(url), decode_options(STRICT|RAW))
			expect(inout v[:], b_err == nil && same(b[:], data))
		}
	}
}

test_paths_agree :: proc(inout v: []int) {
	data := pattern(64, 37, 11)
	for variant in 0..<4 {
		enc, dec, options := enc_table(variant&1 != 0), dec_table(variant&1 != 0), encode_options(variant&2 != 0)
		for n in 0..=len(data) {
			encoded := base64.encode(data[:n], enc, options)
			expect(inout v[:], len(encoded) == base64.encoded_len(data[:n], options))
			decoded, err := base64.decode(encoded, dec)
			expect(inout v[:], err == nil && same(decoded[:], data[:n]))

			buf: [128]u8
			into_buf, e_err := base64.encode_into_buf(inout buf[:], data[:n], enc, options)
			expect(inout v[:], e_err == nil && string(into_buf) == encoded)
			decoded_buf, d_err := base64.decode_into_buf(inout buf[:], encoded, dec)
			expect(inout v[:], d_err == nil && same(decoded_buf, data[:n]))

			there, back: Sink
			expect(inout v[:], base64.encode_into(inout there, sink_write, data[:n], enc, options) == .None && string(there.out[:]) == encoded)
			expect(inout v[:], base64.decode_into(inout back, sink_write, encoded, dec) == nil && same(back.out[:], data[:n]))
		}
	}
}

test_into_buf :: proc(inout v: []int) {
	data := [6]u8{0xFB, 0xEF, 0xFF, 0x01, 0x7A, 0x00}
	for n in 0..=len(data) {
		raw_len := base64.encoded_len(data[:n], encode_options(true))
		// The tail is a canary: raw output must not write pad bytes past
		// the advertised length, even with a buffer that covers them.
		canary: [64]u8
		for i in 0..<len(canary) {
			canary[i] = 0xA5
		}
		encoded, err := base64.encode_into_buf(inout canary[:raw_len], data[:n], options = encode_options(true))
		expect(inout v[:], err == nil && len(encoded) == raw_len)
		for x in canary[raw_len:] {
			expect(inout v[:], x == 0xA5)
		}
		decoded, derr := base64.decode(string(canary[:raw_len]), options = decode_options(STRICT|RAW))
		expect(inout v[:], derr == nil && same(decoded[:], data[:n]))
		if raw_len > 0 {
			_, serr := base64.encode_into_buf(inout canary[:raw_len-1], data[:n], options = encode_options(true))
			expect(inout v[:], code(serr) == 'S')
		}
	}

	buf: [8]u8
	foo := bytes_of("foo")
	_, e1 := base64.encode_into_buf(inout buf[:3], foo[:])
	expect(inout v[:], code(e1) == 'S')
	_, e2 := base64.encode_into_buf(inout buf[:3], foo[:1])
	expect(inout v[:], code(e2) == 'S')
	f, e3 := base64.encode_into_buf(inout buf[:4], foo[:1])
	expect(inout v[:], e3 == nil && string(f) == "Zg==")
	_, e4 := base64.decode_into_buf(inout buf[:2], "Zm9v")
	expect(inout v[:], code(e4) == 'S')
	d, e5 := base64.decode_into_buf(inout buf[:3], "Zm9v")
	expect(inout v[:], e5 == nil && string(d) == "foo")
	g, e6 := base64.decode_into_buf(inout buf[:], "Zm8", options = decode_options(STRICT|RAW))
	expect(inout v[:], e6 == nil && string(g) == "fo")
	_, e7 := base64.decode_into_buf(inout buf[:], "Zm8=", options = decode_options(STRICT|RAW))
	expect(inout v[:], code(e7) == 'P')
}

test_writer :: proc(inout v: []int) {
	foobar := bytes_of("foobar")
	one: Sink
	expect(inout v[:], base64.decode_into(inout one, sink_write, "Zm9v", options = decode_options(STRICT)) == nil && string(one.out[:]) == "foo")
	expect(inout v[:], code(base64.decode_into(inout one, sink_write, "Zh==", options = decode_options(STRICT))) == 'N')
	expect(inout v[:], code(base64.decode_into(inout one, sink_write, "QUJDQ")) == 'M')
	two: Sink
	expect(inout v[:], base64.encode_into(inout two, sink_write, foobar[:4], options = encode_options(true)) == .None && string(two.out[:]) == "Zm9vYg")
	three: Sink
	expect(inout v[:], base64.encode_into(inout three, sink_write, foobar[:5], base64.ENC_URL_TABLE, encode_options(true)) == .None && string(three.out[:]) == "Zm9vYmE")
	four: Sink
	expect(inout v[:], base64.encode_into(inout four, sink_write, foobar[:0], options = encode_options(true)) == .None && len(four.out) == 0 && four.calls == 0)

	// writer_error
	failing := Sink{room = 1}
	expect(inout v[:], base64.encode_into(inout failing, sink_write, foobar[:3]) == .Unexpected_EOF)
	failing = Sink{room = 1}
	expect(inout v[:], code(base64.decode_into(inout failing, sink_write, "Zm9v")) == 'E')

	// writer_chunks
	data := pattern(3000, 7, 0)
	want := base64.encode(data[:])
	encoding: Sink
	expect(inout v[:], base64.encode_into(inout encoding, sink_write, data[:]) == .None && string(encoding.out[:]) == want && encoding.calls == 4)
	decoding: Sink
	expect(inout v[:], base64.decode_into(inout decoding, sink_write, want) == nil && same(decoding.out[:], data[:]) && decoding.calls == 3)

	// writer_chunk_boundaries: every length close to one, and every eighth of the others to save time
	data = pattern(2800, 13, 5)
	for n in 0..=len(data) {
		if n%768 > 4 && n%768 < 764 && n%1023 > 3 && n%1023 < 1020 && n%8 != 0 {
			continue
		}
		for raw in 0..<2 {
			text := base64.encode(data[:n], options = encode_options(raw == 1))
			to: Sink
			expect(inout v[:], base64.encode_into(inout to, sink_write, data[:n], options = encode_options(raw == 1)) == .None && string(to.out[:]) == text)
			back: Sink
			expect(inout v[:], base64.decode_into(inout back, sink_write, text) == nil && same(back.out[:], data[:n]))
		}
	}
}

test_decoded_len :: proc(inout v: []int) {
	data := pattern(40, 5, 3)
	for n in 0..=len(data) {
		padded := base64.encode(data[:n])
		raw := base64.encode(data[:n], options = encode_options(true))
		texts := [2]string{padded, raw}
		masks := [5]int{0, STRICT, 0, RAW, STRICT|RAW}
		for mask, i in masks {
			length, err := base64.decoded_len(texts[0 if i < 2 else 1], options = decode_options(mask))
			expect(inout v[:], err == .None && length == n)
		}
	}
	length, err := base64.decoded_len("!!!!")
	expect(inout v[:], length == 3 && err == .None)
	_, err = base64.decoded_len("QUJDQ")
	expect(inout v[:], err == .Malformed_Quantum)
	_, err = base64.decoded_len("QQ", options = decode_options(STRICT))
	expect(inout v[:], err == .Invalid_Padding)
	_, err = base64.decoded_len("QR==", options = decode_options(STRICT))
	expect(inout v[:], err == .Non_Canonical)
}

report :: proc(name: string, v: [2]int) { fmt.println(name, "checked:", v[0], "vectors that failed:", v[1]) }

upstream_tests :: proc() {
	v: [2]int
	test_vectors(inout v[:])
	report("vectors", v)
	v = [2]int{}
	test_cases(inout v[:])
	report("cases", v)
	v = [2]int{}
	test_tables(inout v[:])
	report("tables", v)
	v = [2]int{}
	test_roundtrip(inout v[:])
	report("roundtrip", v)
	v = [2]int{}
	test_paths_agree(inout v[:])
	report("paths agree", v)
	v = [2]int{}
	test_into_buf(inout v[:])
	report("into a buffer", v)
	v = [2]int{}
	test_writer(inout v[:])
	report("into a writer", v)
	v = [2]int{}
	test_decoded_len(inout v[:])
	report("decoded_len", v)
}

// --- the same calls, seen from outside

// Decodes `text` in every way there is. The errors of all ways go into the digest; that of `decode` is returned.
probe :: proc(inout d: []u64, text: string, table: [256]i8, mask: int) -> u8 {
	options := decode_options(mask)
	decoded, err := base64.decode(text, table, options)
	add_bytes(inout d[:], decoded[:])
	add(inout d[:], u64(code(err)))

	n, len_err := base64.decoded_len(text, table, options)
	add(inout d[:], u64(n))
	add(inout d[:], u64(decode_code(len_err)))

	// What it wrote before it found something wrong counts too.
	buf: [300]u8
	size := -1
	{
		into, buf_err := base64.decode_into_buf(inout buf[:], text, table, options)
		size = len(into)
		add(inout d[:], u64(code(buf_err)))
	}
	add(inout d[:], u64(size))
	add_bytes(inout d[:], buf[:n+1])
	if n > 0 {
		_, short_err := base64.decode_into_buf(inout buf[:n-1], text, table, options)
		add(inout d[:], u64(code(short_err)))
		add_bytes(inout d[:], buf[:n+1])
	}

	to := Sink{step = 2}
	add(inout d[:], u64(code(base64.decode_into(inout to, sink_write, text, table, options))))
	add_bytes(inout d[:], to.out[:])
	return code(err)
}

// `text` in hexadecimal digits, and the error for each table and each set of options.
probe_all :: proc(text: []u8) {
	print_hex(text)
	fmt.print(" ")
	d: Digest
	for url in 0..<2 {
		codes: [8]u8
		for mask in 0..<8 {
			codes[mask] = probe(inout d[:], string(text), dec_table(url == 1), mask)
		}
		fmt.print(string(codes[:]), "")
	}
	fmt.printf("%016x\n", d[0])
}

// Every text of up to 4 characters: with and without bits that a short group leaves over, padding, what only one of
// the tables has, and what none has.
short_inputs :: proc() {
	alphabet := [8]u8{'A', 'B', 'E', '=', '/', '-', '\n', 0xff}
	for n in 0..=4 {
		for number in uint(0)..<uint(1)<<uint(3*n) {
			text: [4]u8
			for i in 0..<n {
				text[i] = alphabet[number>>uint(3*(n-1-i))&7]
			}
			probe_all(text[:n])
		}
	}

	// Longer ones of fewer characters, many in a line.
	fewer := [4]u8{'A', 'R', '=', '!'}
	for n in 5..=6 {
		d: Digest
		for number in uint(0)..<uint(1)<<uint(2*n) {
			text: [6]u8
			for i in 0..<n {
				text[i] = fewer[number>>uint(2*(n-1-i))&3]
			}
			for mask in 0..<8 {
				probe(inout d[:], string(text[:n]), dec_table(number&1 == 1), mask)
			}
			if number%32 == 31 {
				fmt.printf("%d characters to %d %016x\n", n, number, d[0])
			}
		}
	}
}

// Each byte in each place of a group and of a short group.
every_byte :: proc() {
	for place in 0..<7 {
		for url in 0..<2 {
			d: Digest
			for c in 0..<256 {
				text := [7]u8{'A', 'A', 'A', 'A', 'A', 'A', 'A'}
				text[place] = u8(c)
				lenient := probe(inout d[:], string(text[:]), dec_table(url == 1), 0)
				strict := probe(inout d[:], string(text[:]), dec_table(url == 1), STRICT|RAW)
				if c%64 == 0 {
					fmt.print("place", place, url, c, "")
				}
				codes := [2]u8{lenient, strict}
				fmt.print(string(codes[:]))
				if c%64 == 63 {
					fmt.println()
				}
			}
			fmt.printf("place %d %d %016x\n", place, url, d[0])
		}
	}
}

encodings :: proc() {
	for c in 0..<256 {
		one := [1]u8{u8(c)}
		fmt.print(base64.encode(one[:]), base64.encode(one[:], base64.ENC_URL_TABLE, encode_options(true)), "")
		if c%8 == 7 {
			fmt.println()
		}
	}
	d: Digest
	for number in 0..<65536 {
		two := [2]u8{u8(number>>8), u8(number)}
		buf: [5]u8
		for url in 0..<2 {
			table := enc_table(url == 1)
			_, err := base64.encode_into_buf(inout buf[:], two[:], table, encode_options(number&1 == url))
			add(inout d[:], u64(code(err)))
			add_bytes(inout d[:], buf[:])
		}
		if number%512 == 511 {
			fmt.printf("two bytes to %d %016x\n", number, d[0])
		}
	}

	state := [1]u32{2463534242}
	for n in 0..=70 {
		data: [dynamic]u8
		for _ in 0..<n {
			append(inout data, u8(random(inout state[:])))
		}
		fmt.println(n, base64.encode(data[:]), base64.encode(data[:], base64.ENC_URL_TABLE, encode_options(true)))
	}
}

// Longer texts, whole and with one character changed, added or missing.
damaged_inputs :: proc() {
	state := [1]u32{88172645}
	damage := [10]u8{'=', '!', '-', '_', '+', '/', 'A', 'B', 0, 0x80}
	for i in 0..<1500 {
		data: [dynamic]u8
		for _ in 0..<random(inout state[:])%60 { // a new end for every step
			append(inout data, u8(random(inout state[:])))
		}
		url := random(inout state[:])&1 == 1
		text := bytes_of(base64.encode(data[:], enc_table(url), encode_options(random(inout state[:])&1 == 1)))
		x := damage[random(inout state[:])%10]
		at := int(random(inout state[:])) % (len(text) + 1)
		switch random(inout state[:]) % 4 {
		case 0:
			if at < len(text) {
				text[at] = x
			}
		case 1:
			append(inout text, x)
		case 2:
			if len(text) > 0 {
				pop(inout text)
			}
		}
		d: Digest
		codes: [8]u8
		for mask in 0..<8 {
			codes[mask] = probe(inout d[:], string(text[:]), dec_table(url), mask)
		}
		fmt.printf("damaged %d %d ", i, len(text))
		fmt.print(string(codes[:]), "")
		fmt.printf("%016x\n", d[0])
	}
}

// Tables of the caller's own. Numbers of 64 and up are no digits either, but the strict check looks only for negative ones.
own_tables :: proc() {
	enc := enc_table(false)
	for i in 0..<len(enc) {
		enc[i] = u8(i*5 + 40) // has '=' and bytes above 127 in it
	}
	data := pattern(64, 41, 3)
	for n in 0..=len(data) {
		d: Digest
		buf: [90]u8
		_, err := base64.encode_into_buf(inout buf[:], data[:n], enc, encode_options(n%2 == 1))
		add_bytes(inout d[:], buf[:])
		fmt.printf("own encoding %d %d %016x\n", n, code(err), d[0])
	}

	dec := dec_table(false)
	dec['a'], dec['b'], dec['c'], dec['d'], dec['e'], dec['='] = 64, 80, 127, -128, 0, 48
	letters := [8]u8{'A', 'R', 'a', 'b', 'c', 'd', 'e', '='}
	d: Digest
	for number in 0..<4096 {
		text := [6]u8{'A', 'B', letters[number>>9&7], letters[number>>6&7], letters[number>>3&7], letters[number&7]}
		if number%64 == 0 {
			fmt.print("own decoding", number, "")
		}
		lenient := probe(inout d[:], string(text[:]), dec, 0)
		codes := [3]u8{
			lenient,
			probe(inout d[:], string(text[:]), dec, STRICT|OPTIONAL),
			probe(inout d[:], string(text[3:]), dec, STRICT|OPTIONAL),
		}
		fmt.print(string(codes[:]))
		if number%64 == 63 {
			fmt.printf(" %016x\n", d[0])
		}
	}
}

// Writers that take little, fail in the middle, or take nothing.
writers :: proc() {
	data := pattern(2000, 31, 7)
	text := base64.encode(data[:])
	steps := [7]int{0, 1, 3, 100, 1023, 1024, 5000}
	rooms := [8]int{0, 1, 4, 1000, 1023, 1024, 1025, 2500}
	for step in steps {
		for room in rooms {
			a := Sink{step = step, room = room}
			a_err := base64.encode_into(inout a, sink_write, data[:])
			b := Sink{step = step, room = room}
			b_err := base64.decode_into(inout b, sink_write, text)
			d: Digest
			add_bytes(inout d[:], a.out[:])
			add_bytes(inout d[:], b.out[:])
			codes := [2]u8{io_code(a_err), code(b_err)}
			fmt.print("writer", step, room, string(codes[:]), a.calls, len(a.out), b.calls, len(b.out), "")
			fmt.printf("%016x\n", d[0])
		}
	}
	a := Sink{stuck = true}
	b := Sink{stuck = true}
	a_err := base64.encode_into(inout a, sink_write, data[:])
	b_err := base64.decode_into(inout b, sink_write, text)
	stuck := [2]u8{io_code(a_err), code(b_err)}
	fmt.println("stuck", string(stuck[:]), a.calls, b.calls)

	// Writers that miscount, or fail after they took everything.
	lies := [6]int{0, 1, -1, -500, -5000, 500}
	errs := [3]base64.IO_Error{.None, .EOF, .Invalid_Write}
	for lie in lies {
		for err in errs {
			e := Sink{step = 700, lie = lie, err = err}
			e_err := base64.encode_into(inout e, sink_write, data[:])
			f := Sink{step = 700, lie = lie, err = err}
			f_err := base64.decode_into(inout f, sink_write, text)
			codes := [2]u8{io_code(e_err), code(f_err)}
			fmt.println("miscounting", lie, string(codes[:]), e.calls, len(e.out), f.calls, len(f.out))
		}
	}

	// What is wrong only in the second piece comes out after the first was written.
	broken := bytes_of(text)
	broken[1500] = '!'
	c: Sink
	c_err := code(base64.decode_into(inout c, sink_write, string(broken[:])))
	broken[1500] = '='
	late := [2]u8{c_err, code(base64.decode_into(inout c, sink_write, string(broken[:])))}
	fmt.println("late", string(late[:]), c.calls, len(c.out))
}

main :: proc() {
	upstream_tests()
	encodings()
	short_inputs()
	every_byte()
	damaged_inputs()
	own_tables()
	writers()
}
