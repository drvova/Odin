package json

import "std:strings"

// Where `core:encoding/json` is lenient on purpose and RFC 8259 is not, or leaves it open, so that no comparison with it covers this,
// and what it does not have: positions, pieces, and a depth limit to choose.

@(private)
expect_error :: proc(text: string, err: Error, offset, line, column: int) {
	v, e, pos := parse_string(text)
	assert(v == nil && e == err)
	assert(pos.offset == offset && pos.line == line && pos.column == column)
	assert(!is_valid(text))
}

@(private)
expect_text :: proc(text, want: string) {
	v, err, _ := parse_string(text)
	assert(err == .None)
	out, unparse_err := unparse(v)
	assert(unparse_err == .None && out == want)
}

@(test)
zero_bytes_after_the_value :: proc() {
	expect_error("[1]\x00", .Unexpected_Token, 3, 1, 4)
	expect_error("{\"x\": 1}\x00\x00", .Unexpected_Token, 8, 1, 9)
	expect_error("[1] \n\x00", .Unexpected_Token, 5, 2, 1)
	expect_error("1\x00", .Unexpected_Token, 1, 1, 2)
	expect_error("\x00", .Unexpected_Token, 0, 1, 1)
}

@(test)
half_a_surrogate_pair :: proc() {
	expect_error(`"\ud800"`, .Lone_Surrogate, 1, 1, 2)
	expect_error(`"\udc00"`, .Lone_Surrogate, 1, 1, 2)
	expect_error(`"ab\uDBFFx"`, .Lone_Surrogate, 3, 1, 4)
	expect_error(`"\ud83d\ud83d\ude00"`, .Lone_Surrogate, 1, 1, 2)
	expect_error(`"\ude00\ud83d"`, .Lone_Surrogate, 1, 1, 2)
	expect_error(`"\ud83d\n"`, .Lone_Surrogate, 1, 1, 2)
	expect_error(`"\ud83d\u0041"`, .Lone_Surrogate, 1, 1, 2)
	expect_error("\"\\ud83d\xc3\xa9\"", .Lone_Surrogate, 1, 1, 2)
	expect_error(`{"\udfff": 1}`, .Lone_Surrogate, 2, 1, 3)
	expect_text(`"\ud83d\ude00\uD800\uDC00\udbff\udfff"`, "\"😀𐀀\\udbff\\udfff\"")
}

@(test)
positions_of_errors :: proc() {
	expect_error("", .Unexpected_Token, 0, 1, 1)
	expect_error(" \n\n ", .Unexpected_Token, 4, 3, 2)
	expect_error("[1,\n @]", .Unexpected_Token, 5, 2, 2)
	expect_error("[1,\r\n 01]", .Invalid_Number, 6, 2, 2)
	expect_error("[1,\n2,\n]", .Unexpected_Token, 7, 3, 1)
	expect_error("{\"a\":1,\n}", .Unexpected_Token, 8, 2, 1)
	expect_error("{\"a\" 1}", .Expected_Colon_After_Key, 5, 1, 6)
	expect_error("{1:1}", .Expected_String_For_Object_Key, 1, 1, 2)
	expect_error("{\"a\":1,\n \"b\":2,\n  \"\\u0061\":[3]}", .Duplicate_Object_Key, 18, 3, 3)
	expect_error("[\"abc", .String_Not_Terminated, 1, 1, 2)
	expect_error("[\"abc\\", .String_Not_Terminated, 1, 1, 2)
	expect_error("[\"a\\qc\"]", .Invalid_Escape, 3, 1, 4)
	expect_error("[\"a\\u12g4\"]", .Invalid_Escape, 3, 1, 4)
	expect_error("[\"a\nc\"]", .Control_Character, 3, 1, 4)
	expect_error("\"\x1f\"", .Control_Character, 1, 1, 2)
	expect_error("[\"ab\xc3\"]", .Invalid_Utf8, 4, 1, 5)
	expect_error("[\"ab\xe2\x82x\"]", .Invalid_Utf8, 4, 1, 5)
	expect_error("[\"\xf4\x90\x80\x80\"]", .Invalid_Utf8, 2, 1, 3)
	expect_error("\xef\xbb\xbf[1,\n2", .Unexpected_Token, 8, 2, 2)
	expect_error("\xef\xbb", .Unexpected_Token, 0, 1, 1)
	expect_error("[1] 2", .Unexpected_Token, 4, 1, 5)
}

@(private)
nested :: proc(open, close: string, depth: int) -> String {
	b := strings.builder_make()
	for _ in 0..<depth {
		strings.write_string(inout b, open)
	}
	strings.write_byte(inout b, '1')
	for _ in 0..<depth {
		strings.write_string(inout b, close)
	}
	return strings.finish(sink b)
}

@(test)
depth_limit :: proc() {
	for limit in 0..<12 {
		for depth in 0..<14 {
			text := nested("[", "]", depth)
			v, err, pos := parse_string(text, true, limit)
			assert((err == .None) == (depth <= limit))
			assert((v == nil) == (depth > limit) && is_valid(text, limit) == (depth <= limit))
			if err != .None {
				assert(err == .Max_Depth_Exceeded && pos.offset == limit)
			}
		}
	}
	for depth in 500..<503 {
		text := nested(`{"a":[`, "]}", depth/2)
		_, err, _ := parse_string(text, true, depth/2*2)
		assert(err == .None)
		_, err, _ = parse_string(text, true, depth/2*2-1)
		assert(err == .Max_Depth_Exceeded)
	}
	expect_error(nested("[", "]", 100_000), .Max_Depth_Exceeded, MAX_DEPTH, 1, MAX_DEPTH+1)
}

@(private)
SAMPLE :: "\xef\xbb\xbf {\"k\\u00e9y\":[ -12.5e+3,\r\n0,\"a\\ud83d\\ude00é中😀\\n\\\\\" ,true,\tfalse , null],\n\"\":{\"x\":{ }, \"y\" :-0},\"z\":1E5 } \n"

@(private)
same_tokens :: proc(a, b: []Token) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i in 0..<len(a) {
		if a[i].kind != b[i].kind || a[i].text != b[i].text || a[i].err != b[i].err || !same_pos(a[i].pos, b[i].pos) || !same_pos(a[i].err_pos, b[i].err_pos) {
			return false
		}
	}
	return true
}

@(private)
same_pos :: proc(a, b: Pos) -> bool { return a.offset == b.offset && a.line == b.line && a.column == b.column }

// Whole, byte by byte with empty pieces in between, and cut at every one or two places.
@(private)
expect_same_in_pieces :: proc(text: string, twice: bool) {
	whole := [1]string{text}
	want := tokenize(whole[:])
	last := len(want) - 1
	assert(want[last].kind == .EOF || want[last].err != .None)

	bytes: [dynamic]string
	for i in 0..<len(text) {
		append(inout bytes, text[i:i+1], "")
	}
	got := tokenize(bytes[:])
	assert(same_tokens(want[:], got[:]))
	for i in 0..=len(text) {
		for j in i..=(len(text) if twice else i) {
			pieces := [3]string{text[:i], text[i:j], text[j:]}
			got = tokenize(pieces[:])
			assert(same_tokens(want[:], got[:]))
		}
	}

	// Every token has the line and the column that its offset has.
	for i in 0..<len(want) {
		for pos in ([2]Pos{want[i].pos, want[i].err_pos}) {
			if want[i].err == .None && pos.line == 0 {
				continue
			}
			line, column := 1, 1
			for k in 0..<pos.offset {
				column += 1
				if text[k] == '\n' {
					line += 1
					column = 1
				}
			}
			assert(line == pos.line && column == pos.column)
		}
	}
}

@(test)
tokens_in_pieces :: proc() {
	expect_same_in_pieces(SAMPLE, true)
	text, err, _ := parse_string(SAMPLE)
	assert(err == .None)
	out, _ := unparse(text)
	assert(out == `{"kéy":[-12500.0,0,"a😀é中😀\n\\",true,false,null],"":{"x":{},"y":0},"z":100000.0}`)

	// The same for damaged text: one byte is another.
	x := u32(2463534242)
	sample := SAMPLE
	for _ in 0..<150 {
		x ~= x << 13
		x ~= x >> 17
		x ~= x << 5
		bytes := strings.to_bytes(sample)
		bytes[int(x>>8)%len(bytes)] = u8(x)
		expect_same_in_pieces(string(bytes[:]), false)
	}
}

@(test)
an_error_is_the_end :: proc() {
	t := make_tokenizer()
	at := 0
	token, ok := next_token(inout t, "[ ' 1", inout at)
	assert(ok && token.kind == .Open_Bracket && at == 1)
	token, ok = next_token(inout t, "[ ' 1", inout at)
	assert(ok && token.err == .Illegal_Character && token.pos.offset == 2)
	token, ok = next_token(inout t, "[ ' 1", inout at)
	assert(ok && token.err == .Illegal_Character)
	token = last_token(inout t)
	assert(token.err == .Illegal_Character && token.pos.offset == 2)

	// A number does not end before something follows.
	t = make_tokenizer()
	at = 0
	token, ok = next_token(inout t, "12", inout at)
	assert(!ok && at == 2)
	at = 0
	token, ok = next_token(inout t, "3 ", inout at)
	assert(ok && at == 1 && token.text == "123" && token.kind == .Integer)
	token = last_token(inout t)
	assert(token.kind == .EOF)
}

@(test)
members_keep_their_order :: proc() {
	expect_text(`{"b": 1, "a": {"d": [], "c": {}}, "": 2}`, `{"b":1,"a":{"d":[],"c":{}},"":2}`)
	v, _, _ := parse_string(`{"b": 1, "a": 2, "c": 3}`)
	assert(object_set(inout v, "b", string_value("x")) && object_set(inout v, "0", nil) && object_remove(inout v, "a"))
	b := strings.builder_make()
	strings.write_string(inout b, "> ")
	assert(unparse_to_builder(inout b, v) == .None)
	assert(strings.to_string(b) == `> {"b":"x","c":3,"0":null}`)
	assert(!array_append(inout v, nil) && length(v) == 3)
	n := Value(Integer(1))
	assert(!object_set(inout n, "a", clone_value(v)) && !object_remove(inout n, "a") && length(n) == 0)
}

@(test)
numbers :: proc() {
	v, err, _ := parse_string("[1, 1.0, 1e0, -0, -0.0]", false)
	text, _ := unparse(v)
	assert(err == .None && text == "[1.0,1.0,1.0,-0.0,-0.0]")
	expect_text("[1, 1.0, 1e0, -0, -0.0, -9223372036854775808]", "[1,1.0,1.0,0,-0.0,-9223372036854775808]")

	// What does not fit is not an error, but cannot be written.
	v, err, _ = parse_string("[1, 1e999]")
	assert(err == .None)
	none, unparse_err := unparse(v)
	assert(unparse_err == .Non_Finite_Float && none == "")
	text, unparse_err = unparse(v, Marshal_Options{non_finite_as_null = true})
	assert(unparse_err == .None && text == "[1,null]")
	assert(equal(v, clone_value(v)) && !equal(Integer(1), Float(1)))

	// A NaN is equal to itself here, or no value with one would be equal to its clone.
	infinity := 1.0e308
	infinity *= 10
	nan := infinity - infinity
	assert(nan != nan && equal(Float(nan), Float(nan)) && !equal(Float(nan), Float(1)))
	text, unparse_err = unparse(Float(nan))
	assert(unparse_err == .Non_Finite_Float && text == "")
}

@(test)
invalid_text_in_a_value :: proc() {
	text, _ := unparse(string_value("A\xffZ\xed\xa0\x80"))
	assert(text == "\"A\ufffdZ\ufffd\ufffd\ufffd\"")
	assert(is_valid(text))
}
