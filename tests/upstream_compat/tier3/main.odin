// JSON: what upstream tests in strict mode, RFC 8259's examples, numbers that are hard to round, and many random documents, whole,
// in pieces and damaged.
//
// Left out, because the port is stricter on purpose: zero bytes after the value, and `\u` escapes with half of a surrogate pair.
// `deviates` finds them. The package has tests of its own for them.
package main

import "core:fmt"
import "json"

Case :: struct { err, text: string }

// strict_json, review_strict_numbers_and_strings, review_trailing_content, review_invalid_utf8, malformed_object_frees_its_partial_allocations,
// review_json5_keys_and_commas and more of tests/core/encoding/json. The names of errors are those that upstream expects, where it does.
@(rodata)
INVALID := [?]Case{
	{"Unexpected_Token", `{"x": 1,}`},
	{"Unexpected_Token", `{"list": [1,]}`},
	{"Unexpected_Token", `{"other": [1,]}`},
	{"Unexpected_Token", `{"other": {"a": 1,}}`},
	{"Unexpected_Token", `{"x": 1} x`},
	{"Unexpected_Token", `{"x": 1}}`},
	{"Unexpected_Token", `{"x": 1}{"x": 2}`},
	{"Unexpected_Token", "{\"x\": 1}\x00x"},
	{"Invalid_Number", `{"x": 01}`},
	{"Invalid_Number", `{"x": -01}`},
	{"Invalid_Number", `{"x": 1.}`},
	{"Invalid_Number", `{"x": 1e}`},
	{"Invalid_Number", `{"x": 1e+}`},
	{"Invalid_Number", `{"x": 1.e5}`},
	{"Invalid_Number", `{"list": [01]}`},
	{"Invalid_Number", `{"other": 01}`},
	{"Invalid_String", `{"name": "\uzzzz"}`},
	{"Invalid_String", `{"name": "\'"}`},
	{"Invalid_String", `{"name": "\x41"}`},
	{"Invalid_String", "{\"name\": \"a\tb\"}"},
	{"Invalid_String", `{"name": "abc}`},
	{"Invalid_String", `{"\x41": 1}`},
	{"Unexpected_Token", "{\"x\":\v1}"},
	{"Unexpected_Token", "{\"x\": 1}\f"},
	{"Invalid_Number", `[1e]`},
	{"Invalid_Number", `[01]`},
	{"Invalid_Number", `[-01]`},
	{"Invalid_Number", `[1.]`},
	{"Invalid_Number", `[1.e5]`},
	{"", `[.5]`},
	{"Invalid_Number", `[1e+]`},
	{"Invalid_String", `["\q"]`},
	{"Invalid_String", "[\"a\x01b\"]"},
	{"Invalid_String", `["a`},
	{"Invalid_String", `["\uZZZZ"]`},
	{"", `['a']`},
	{"", `[+1]`},
	{"", `[-Infinity]`},
	{"", `[NaN]`},
	{"Invalid_String", `{"\uZZZZ":1}`},
	{"Invalid_Number", `{"a":1e}`},
	{"Invalid_Number", `{"a":{"b":01}}`},
	{"Invalid_String", `{"\q":1}`},
	{"Invalid_String", "{\"a\x01\":1}"},
	{"", `{'a':1}`},
	{"Unexpected_Token", ""},
	{"Unexpected_Token", "["},
	{"Unexpected_Token", "[1"},
	{"Unexpected_Token", "[1,"},
	{"Unexpected_Token", "[@]"},
	{"Unexpected_Token", `{"a":`},
	{"Unexpected_Token", `{"a":1`},
	{"Invalid_String", `"abc`},
	{"Invalid_String", `["abc`},
	{"Unexpected_Token", `[1] 2`},
	{"Unexpected_Token", `1 2`},
	{"Unexpected_Token", `[1]]`},
	{"Unexpected_Token", `{} x`},
	{"Unexpected_Token", `"a" "b"`},
	{"Unexpected_Token", "[1]\x00garbage"},
	{"Unexpected_Token", "[1]\x00 "},
	{"Unexpected_Token", "[1]\x00\x00]"},
	{"Unexpected_Token", `[1],`},
	{"Unexpected_Token", `{}{}`},
	{"Unexpected_Token", "[1] // c"},
	{"Unexpected_Token", "[1] /* c */"},
	{"Unexpected_Token", "[/**/1]"},
	{"Invalid_String", "[\"a\xffb\"]"},
	{"Invalid_String", "[\"\\n\xff\"]"},
	{"Invalid_String", "[\"\xc0\xaf\"]"},
	{"Invalid_String", "[\"\xed\xa0\x80\"]"},
	{"Invalid_String", "[\"\xf4\x90\x80\x80\"]"},
	{"Invalid_String", "[\"\xe0\x9f\xbf\"]"},
	{"Invalid_String", "[\"\xf0\x8f\xbf\xbf\"]"},
	{"Invalid_String", "[\"\xe2\x82\"]"},
	{"Invalid_String", "[\"\xe2\x82"},
	{"", `{ broken not json`},
	{"Expected_Colon_After_Key", `{"a" 1}`},
	{"Unexpected_Token", `{"a": }`},
	{"Duplicate_Object_Key", `{"a": 1, "a": 2}`},
	{"Duplicate_Object_Key", `{"a": 1, "\u0061": 2}`},
	{"Duplicate_Object_Key", `{"": [], "b": {"": 1, "c": 2}, "": 0}`},
	{"Expected_Colon_After_Key", `{"a": {"b" 1}}`},
	{"Expected_Colon_After_Key", `{"a": {"b": {"c" 1}}}`},
	{"Unexpected_Token", `{"a": [1, }`},
	{"Invalid_String", "[\"\\1\"]"},
	{"Invalid_String", "[\"\\01\"]"},
	{"Invalid_String", "[\"a\rb\"]"},
	{"Invalid_String", "[\"a\nb\"]"},
	{"Invalid_String", "[\"\\"},
	{"Invalid_String", "[\"\\u"},
	{"Invalid_String", "[\"\\u00"},
	{"Invalid_String", "[\"\\u00e"},
	{"", `{$a:1}`},
	{"", `{null:1}`},
	{"", `{1:1}`},
	{"", `{a b:1}`},
	{"Unexpected_Token", `[1,,2]`},
	{"Unexpected_Token", `[,1]`},
	{"", `{,}`},
	{"", `[$]`},
	{"", `[1 2]`},
	{"", `{"a":1 "b":2}`},
	{"", `[1:2]`},
	{"", `{"a","b"}`},
	{"", "\xef\xbb"},
	{"", "\xef\xbb\xbf"},
	{"", " \xef\xbb\xbf1"},
	{"", "\xc2\xa01"},
	{"", "-"},
	{"", "[-]"},
	{"", "--1"},
	{"", "-a"},
	{"", "1a"},
	{"", "1.5.2"},
	{"", "1e5e5"},
	{"", "1e5.5"},
	{"", "1.5e+-3"},
	{"", "0x10"},
	{"", "00"},
	{"", "-00.5"},
	{"", "1_000"},
	{"", "tru"},
	{"", "truee"},
	{"", "True"},
	{"", "null1"},
	{"", "nul"},
	{"", "}"},
	{"", ","},
	{"", ":"},
	{"", "[1}"},
	{"", `{"a":1]`},
	{"", "\\u0031"},
	{"", "\x7f"},
	// keys_checked_like_values, invalid_utf8_in_string_is_replaced, unmarshal_skip_validation
	{"Invalid_String", "{\"a\tb\":1}"},
	{"Invalid_String", "{\"c\r\":5}"},
	{"Invalid_String", "{\"\xff\":1}"},
	{"Invalid_String", "{\"\\1\":1}"},
	{"Invalid_String", "{\"\\u12\":1}"},
	{"Invalid_String", "{\"a\":1,\"x\":{\"k\x01\":2}}"},
	{"Invalid_String", "{\"a\":1,\"x\":{\"k\\1\":2}}"},
	{"Invalid_String", "[{\"a\n:1},\"x\"]"},
	{"Invalid_String", "\"\xff\xfe\xff\xfe\xff\xfe\xff\xfe\""},
	{"Expected_Colon_After_Key", `{"x" 1}`},
	{"Unexpected_Token", `{"x": 1 "y": 2}`},
	{"", `{"x": 1,`},
	{"", `{"x": [1, 2`},
	{"", `{"x": nope}`},
	// What only JSON5 has: review_json5_comments_and_spaces, review_json5_numbers, review_json5_strings, review_json5_keys_and_commas
	{"", "/***/1"},
	{"", "// c\r1"},
	{"", "[1,// c\n2]"},
	{"", "[1,\u00a02]"},
	{"", "[1,\u20282]"},
	{"", "[1,\ufeff2]"},
	{"", "\u00a0[1,2]\u3000"},
	{"", `[-.5]`},
	{"", `[+.5]`},
	{"", `[.5e1]`},
	{"", `{"a":.5}`},
	{"", `[+Infinity]`},
	{"", `[+NaN]`},
	{"", `[0X1f]`},
	{"", `[-0X10]`},
	{"", `[.]`},
	{"", `[-.]`},
	{"", `[.e5]`},
	{"", `[-.e5]`},
	{"", `[++1]`},
	{"", `[-+1]`},
	{"Invalid_String", `["\9"]`},
	{"Invalid_String", `["\08"]`},
	{"Invalid_String", `["\x4"]`},
	{"Invalid_String", `["\vb"]`},
	{"Invalid_String", "[\"\\q\r\"]"},
	{"Invalid_String", "[\"a\\\nb\"]"},
	{"Invalid_String", "[\"a\\\r\nb\"]"},
	{"", `['\'']`},
	{"", `{a$:1}`},
	{"", `{true:1}`},
	{"", `{Infinity:1}`},
	{"", `{a:1,null:2}`},
	{"", `{-NaN:1}`},
	{"", `[[] []]`},
	{"", "[1\n2]"},
	{"", "a = 1\nb = 2"},
}

@(rodata)
VALID := [?]string{
	// parse_json. Escaped, for a raw string has the line ends of the file, which git may change.
	"\n\t{\n\t  \"firstName\": \"John\",\n\t  \"lastName\": \"Smith\",\n\t  \"isAlive\": true,\n\t  \"age\": 27,\n\t  \"address\": {\n\t\t\"streetAddress\": \"21 2nd Street\",\n\t\t\"city\": \"New York\",\n\t\t\"state\": \"NY\",\n\t\t\"postalCode\": \"10021-3100\"\n\t  },\n\t  \"phoneNumbers\": [\n\t\t{\n\t\t  \"type\": \"home\",\n\t\t  \"number\": \"212 555-1234\"\n\t\t},\n\t\t{\n\t\t  \"type\": \"office\",\n\t\t  \"number\": \"646 555-4567\"\n\t\t}\n\t  ],\n\t  \"children\": [],\n\t  \"spouse\": null\n\t}\n\t",
	// strict_json, review_strict_numbers_and_strings, review_trailing_content, and others of upstream
	`{"x": 0, "list": [10, -1], "other": [1.5e-3, {"a": 0}, []]}`,
	` {"name": "éꯍ"} `,
	"\t{\"name\": \"\\\"\\\\\\/\\b\\f\\n\\r\\t\"}\r\n",
	`[0]`,
	`[-0.5e-3]`,
	`[1E+2]`,
	`["\u00E9\n"]`,
	`{"a\u0001":1}`,
	"[1] \t\r\n",
	"1\n",
	"\n\t[]\r\n",
	`"a" `,
	`["$"]`,
	`"🐛✅"`,
	`"+ + * 😃 - /"`,
	`"A\ufffdZ"`,
	`{"": 9}`,
	"\xef\xbb\xbf[1,\n2]",
	"{\n  \"k\": [\n    1,\n    2.5e3\n  ],\n  \"s\": \"x\\ny\"\n}",
	// RFC 8259, section 13
	"{\n        \"Image\": {\n            \"Width\":  800,\n            \"Height\": 600,\n            \"Title\":  \"View from 15th Floor\",\n            \"Thumbnail\": {\n                \"Url\":    \"http://www.example.com/image/481989943\",\n                \"Height\": 125,\n                \"Width\":  100\n            },\n            \"Animated\" : false,\n            \"IDs\": [116, 943, 234, 38793]\n          }\n      }",
	"[\n        {\n           \"precision\": \"zip\",\n           \"Latitude\":  37.7668,\n           \"Longitude\": -122.3959,\n           \"Address\":   \"\",\n           \"City\":      \"SAN FRANCISCO\",\n           \"State\":     \"CA\",\n           \"Zip\":       \"94107\",\n           \"Country\":   \"US\"\n        },\n        {\n           \"precision\": \"zip\",\n           \"Latitude\":  37.371991,\n           \"Longitude\": -122.026020,\n           \"Address\":   \"\",\n           \"City\":      \"SUNNYVALE\",\n           \"State\":     \"CA\",\n           \"Zip\":       \"94085\",\n           \"Country\":   \"US\"\n        }\n      ]",
	`"Hello world!"`,
	`42`,
	`true`,
	// and section 7
	`"\uD834\uDD1E"`,
	`"\u005C"`,
	// The rest of the grammar.
	`null`,
	`false`,
	`{}`,
	`[]`,
	`[[],[[]],{},{"a":{}}]`,
	`""`,
	`-0`,
	`-0.0`,
	`[0e5, -0e-5, 0.000, 0E+999999999999999999999]`,
	"\"\x7f\u0080\u00a0\u00ad\u2028\ufeff\ue000\U000e0001\U0010ffff\"",
	`"\u0000\u001f\u007f\ud7ff\ue000\uffff\udbff\udfff"`,
	`{"b":1,"a":2,"B":3,"":4,"aa":5,"é":6,"z":7,"\u0000":8,"😀":9,"\uffee":10}`,
}

// marshal_floats, and what other libraries were caught with.
@(rodata)
FLOATS := [?][2]string{
	{"0.0", "0.0"},
	{"-0.0", "-0.0"},
	{"1e0", "1.0"},
	{"-1.5", "-1.5"},
	{"0.1", "0.1"},
	{"0.33333333333333333333", "0.3333333333333333"},
	{"1e6", "1000000.0"},
	{"9007199254740992.0", "9007199254740992.0"},
	{"1e20", "100000000000000000000.0"},
	{"1e21", "1e+21"},
	{"6.02214076e23", "6.02214076e+23"},
	{"1.7976931348623157e308", "1.7976931348623157e+308"},
	{"1e-6", "0.000001"},
	{"1e-7", "1e-07"},
	{"1.234e-17", "1.234e-17"},
	{"5e-324", "5e-324"},
	{"5894.866874872898", "5894.866874872898"},
	{"9007199254740993.0", "9007199254740992.0"},
	{"9007199254740993.00000000000000000000000000000000001", "9007199254740994.0"},
	{"9007199254740995.0", "9007199254740996.0"},
	{"2.2250738585072011e-308", "2.225073858507201e-308"},
	{"2.2250738585072012e-308", "2.2250738585072014e-308"},
	{"2.2250738585072014e-308", "2.2250738585072014e-308"},
	{"2.4703282292062327e-324", "0.0"},
	{"2.4703282292062328e-324", "5e-324"},
	{"-1e-400", "-0.0"},
	{"1e-99999999999999999999999", "0.0"},
	{"0.000000000000000000000000000000000000000000000000000000000000000000000000000001e78", "1.0"},
	{"100000000000000000000000000000000000000000000000000000000000000000000000000000e-77", "1.0"},
	{"1.7976931348623158e308", "1.7976931348623157e+308"},
	{"1448997445238699", "1448997445238699.0"},
	{"3.0517578125e-05", "0.000030517578125"},
	{"1.00000000000000011102230246251565404236316680908203125", "1.0"},
	{"1.00000000000000011102230246251565404236316680908203124", "1.0"},
	{"1.00000000000000011102230246251565404236316680908203126", "1.0000000000000002"},
	{"8.41e21", "8.41e+21"},
	{"9.5367431640625e-7", "9.5367431640625e-07"},
	{"4.35", "4.35"},
	{"123456789012345678", "123456789012345680.0"},
	{"2e22", "2e+22"},
	{"8.589973e9", "8589973000.0"},
	{"5.764607523034235e39", "5.764607523034235e+39"},
	{"1.8e308", ""},
	{"1.7976931348623159e308", ""},
	{"-1e999", ""},
	{"1e99999999999999999999999", ""},
}

// parse_integers_out_of_range
@(rodata)
INTEGERS := [?][2]string{
	{"9223372036854775807", "9223372036854775807"},
	{"-9223372036854775808", "-9223372036854775808"},
	{"9223372036854775808", "-9223372036854775808"},
	{"-9223372036854775809", "9223372036854775807"},
	{"18446744073709551615", "-1"},
	{"18446744073709551616", "0"},
	{"1000000000000000000000000000000000000000000000", "687399551400673280"},
	{"170141183460469231731687303715884105729", "1"},
	{"170141183460469231731687303715884105727", ""},
	{"170141183460469231731687303715884105728", ""},
	{"-170141183460469231731687303715884105728", ""},
	{"-170141183460469231731687303715884105729", ""},
	{"-170141183460469231731687303715884105737", ""},
	{"340282366920938463463374607431768211455", ""},
	{"340282366920938463463374607431768211456", ""},
	{"340282366920938463463374607431768211465", ""},
	{"-340282366920938463463374607431768211455", ""},
	{"99999999999999999999999999999999999999999999999999999999999999999999999999999999", ""},
	{"-0", "0"},
	{"-1", "-1"},
}

// Pieces of random strings. The last ones only damage a document.
@(rodata)
PIECES := [?]string{
	"a", "B", "7", " ", "_", "'", "/", "<", "abc", "Odin", "null", "{", "]", ":", ",",
	"é", "ß", "Ж", "中", "\u2028", "\u200b", "😀", "𝄞", "\U0010ffff", "\x7f", "\u00ad", "\ufffd",
	`\"`, `\\`, `\/`, `\b`, `\f`, `\n`, `\r`, `\t`, `\u0000`, `\u001F`, `\u00e9`, `\u20AC`, `\ud83d\uDE00`, `\uFFFF`, `\u0022`,
}

@(rodata)
SPACES := [?]string{"", "", "", " ", "\n", "\t", "\r\n", "  \n "}

@(rodata)
SCALARS := [?]string{"null", "true", "false", "0", "-0", "-1", "12", "0.0", "1.5e3", "1E-2", "-0.25", "123456789012345678901"}

@(rodata)
DAMAGE := [?]string{
	"\"", "\\", "{", "}", "[", "]", ",", ":", "0", "1", "9", "-", "+", ".", "e", "E", "u", "t", "n", "\n", " ", "\x00", "\x01", "\x1f", "\x7f",
	"\x80", "\xbf", "\xc0", "\xc3", "\xe2", "\xed", "\xf0", "\xf4", "\xff", "/", "'", "a", "f", "d", "D", "8", "_",
}

// Bytes that are put together. A field, for only that is handed on in the same words in both languages.
Text :: struct { buf: [dynamic]u8 }

put :: proc(inout b: Text, s: string) {
	for i in 0..<len(s) {
		append(inout b.buf, s[i])
	}
}

next :: proc(x: u32) -> u32 {
	y := x ~ x<<13
	y ~= y >> 17
	return y ~ y<<5
}

// One of `n`, by the better bits.
pick :: proc(x: u32, n: int) -> int { return int(x>>7) % n }

fold :: proc(h: u64, s: string) -> u64 {
	y := h
	for i in 0..<len(s) {
		y = (y ~ u64(s[i])) * 0x100000001b3
	}
	return (y ~ 0xff) * 0x100000001b3
}

fold_number :: proc(h: u64, n: int) -> u64 {
	y := h
	for i in 0..<4 {
		y = (y ~ u64(n>>uint(8*i)&0xff)) * 0x100000001b3
	}
	return y
}

name :: proc(err: json.Error) -> string {
	switch err {
	case .None: return "None"
	case .Illegal_Character: return "Illegal_Character"
	case .Invalid_Number:    return "Invalid_Number"
	case .Unexpected_Token:  return "Unexpected_Token"
	case .Expected_String_For_Object_Key: return "Expected_String_For_Object_Key"
	case .Duplicate_Object_Key:           return "Duplicate_Object_Key"
	case .Expected_Colon_After_Key:       return "Expected_Colon_After_Key"
	case .Max_Depth_Exceeded:             return "Max_Depth_Exceeded"
	case .String_Not_Terminated, .Invalid_Escape, .Control_Character, .Invalid_Utf8, .Lone_Surrogate:
		return "Invalid_String"
	}
	return "?"
}

kind_name :: proc(kind: json.Token_Kind) -> string {
	#partial switch kind {
	case .Invalid:       return "?"
	case .EOF:           return "."
	case .Null:          return "null"
	case .False:         return "false"
	case .True:          return "true"
	case .Ident:         return "word"
	case .Integer:       return "integer"
	case .Float:         return "float"
	case .String:        return "string"
	case .Colon:         return ":"
	case .Comma:         return ","
	case .Open_Brace:    return "{"
	case .Close_Brace:   return "}"
	case .Open_Bracket:  return "["
	case .Close_Bracket: return "]"
	}
	return "!"
}

hex :: proc(s: string, at: int) -> int {
	value := 0
	for i in at..<at+4 {
		if i >= len(s) {
			return -1
		}
		c := s[i]
		switch c {
		case '0'..='9': value = value*16 + int(c-'0')
		case 'a'..='f': value = value*16 + int(c-'a') + 10
		case 'A'..='F': value = value*16 + int(c-'A') + 10
		case:           return -1
		}
	}
	return value
}

// Whether upstream takes something in `s` that the port does not.
deviates :: proc(s: string) -> bool {
	if len(s) > 0 && s[len(s)-1] == 0 {
		return true
	}
	for i := 0; i+1 < len(s); i += 1 {
		if s[i] != '\\' {
			continue
		}
		i += 1
		if s[i] != 'u' {
			continue
		}
		unit := hex(s, i+1)
		if unit >= 0xd800 && unit < 0xe000 {
			if unit >= 0xdc00 || i+6 >= len(s) || s[i+5] != '\\' || s[i+6] != 'u' {
				return true
			}
			low := hex(s, i+7)
			if low < 0xdc00 || low >= 0xe000 {
				return true
			}
			i += 10
		}
	}
	return false
}

@(rodata)
SORTED := json.Marshal_Options{sort_maps_by_key = true}
@(rodata)
PRETTY := json.Marshal_Options{sort_maps_by_key = true, pretty = true}
@(rodata)
SPACED := json.Marshal_Options{sort_maps_by_key = true, pretty = true, use_spaces = true, spaces = 2}

fold_tokens :: proc(h: u64, s: string) -> u64 {
	y := h
	pieces := [1]string{s}
	tokens := json.tokenize(pieces[:])
	for i in 0..<len(tokens) {
		y = fold(y, kind_name(tokens[i].kind))
		y = fold_number(y, tokens[i].pos.offset)
		y = fold_number(y, tokens[i].pos.line)
		y = fold_number(y, tokens[i].pos.column)
		y = fold(y, name(tokens[i].err))
		if tokens[i].err == .None {
			y = fold(y, tokens[i].text)
		}
	}
	return y
}

// How often something does not hold that has to hold for every document.
broken :: proc(s: string) -> int {
	count := 0
	v, err, _ := json.parse_string(s)
	if json.is_valid(s) != (err == .None) {
		count += 1
	}
	text, unparse_err := json.unparse(v, SORTED)
	copy := json.clone_value(v)
	if !json.equal(v, copy) {
		count += 1
	}
	if err == .None && unparse_err == .None {
		pretty, _ := json.unparse(copy, PRETTY)
		again, again_err, _ := json.parse_string(pretty)
		if again_err != .None || !json.equal(v, again) {
			count += 1
		}
		canonical, _ := json.unparse(again, SORTED)
		if text != canonical {
			count += 1
		}
	}
	// As single bytes, and cut in two at every place, or at some if there are many.
	bytes: [dynamic]string
	for i in 0..<len(s) {
		append(inout bytes, s[i:i+1])
	}
	piecewise, piecewise_err, _ := json.parse_chunks(bytes[:])
	if piecewise_err != err || !json.equal(piecewise, v) {
		count += 1
	}
	for i := 0; i <= len(s); i += 1 + len(s)/8 {
		halves := [2]string{s[:i], s[i:]}
		w, half_err, _ := json.parse_chunks(halves[:])
		if half_err != err || !json.equal(v, w) {
			count += 1
		}
	}
	return count
}

show :: proc(s: string) {
	v, err, _ := json.parse_string(s)
	if err != .None {
		fmt.println("error", name(err))
		return
	}
	canonical, unparse_err := json.unparse(v, SORTED)
	if unparse_err != .None {
		fmt.println("not finite")
		return
	}
	fmt.println(canonical)
	pretty, _ := json.unparse(v, PRETTY)
	fmt.println(pretty)
}

// A document with about `values` values. Sometimes two members of an object have the same name.
random_document :: proc(seed: u32, values: int) -> Text {
	out: Text
	open: [dynamic]u8 // the brackets that are to be closed
	x := seed
	left := values
	for {
		if len(open) > 0 && open[len(open)-1] == '}' {
			append(inout out.buf, '"')
			x = next(x)
			count := pick(x, 4)
			for _ in 0..<count {
				x = next(x)
				put(inout out, PIECES[pick(x, len(PIECES))])
			}
			x = next(x)
			if pick(x, 200) != 0 {
				// Makes the name the only one of its kind.
				for n := len(out.buf); n > 0; n /= 10 {
					append(inout out.buf, u8('0'+n%10))
				}
			}
			append(inout out.buf, '"')
			x = next(x)
			put(inout out, SPACES[pick(x, len(SPACES))])
			append(inout out.buf, ':')
		}
		x = next(x)
		put(inout out, SPACES[pick(x, len(SPACES))])
		left -= 1
		x = next(x)
		opened := false
		choice := pick(x, 10)
		if len(open) == 0 && values > 1 {
			choice = choice % 4
		}
		switch choice {
		case 0, 1, 2, 3:
			object := choice < 2
			append(inout out.buf, '{' if object else '[')
			append(inout open, '}' if object else ']')
			opened = true
		case 4, 5, 6:
			append(inout out.buf, '"')
			x = next(x)
			count := pick(x, 9)
			for _ in 0..<count {
				x = next(x)
				put(inout out, PIECES[pick(x, len(PIECES))])
			}
			append(inout out.buf, '"')
		case 7:
			put(inout out, SCALARS[pick(x>>4, len(SCALARS))])
		case 8:
			if x&0x40 != 0 {
				append(inout out.buf, '-')
			}
			append(inout out.buf, u8('1'+pick(x, 9)))
			x = next(x)
			count := pick(x, 20)
			for _ in 0..<count {
				x = next(x)
				append(inout out.buf, u8('0'+pick(x, 10)))
			}
		case 9:
			append(inout out.buf, u8('0'+pick(x, 10)), '.')
			x = next(x)
			count := 1 + pick(x, 18)
			for _ in 0..<count {
				x = next(x)
				append(inout out.buf, u8('0'+pick(x, 10)))
			}
			if x&0x80 != 0 {
				append(inout out.buf, 'e', '-' if x&0x10 != 0 else '+')
				append(inout out.buf, u8('1'+pick(x, 2)), u8('0'+pick(x>>3, 10)), u8('0'+pick(x>>9, 10)))
			}
		}
		x = next(x)
		put(inout out, SPACES[pick(x, len(SPACES))])
		// Goes on, or closes one or more.
		for {
			if len(open) == 0 {
				return out
			}
			x = next(x)
			if opened && pick(x, 5) != 0 {
				break
			}
			if !opened && left > 0 && pick(x, 4) != 0 {
				append(inout out.buf, ',')
				x = next(x)
				put(inout out, SPACES[pick(x, len(SPACES))])
				break
			}
			append(inout out.buf, pop(inout open))
			x = next(x)
			put(inout out, SPACES[pick(x, len(SPACES))])
			opened = false
		}
	}
}

// Every kind of number, with an exponent up to that of the smallest and largest.
random_float :: proc(seed: u32) -> Text {
	out: Text
	x := next(seed)
	if x&0x100 != 0 {
		append(inout out.buf, '-')
	}
	append(inout out.buf, u8('1'+pick(x, 9)), '.')
	x = next(x)
	digits := 1 + pick(x, 17)
	if pick(x, 16) == 0 {
		digits = 40
	}
	for _ in 0..<digits {
		x = next(x)
		append(inout out.buf, u8('0'+pick(x, 10)))
	}
	append(inout out.buf, 'e')
	x = next(x)
	exp := pick(x, 635) - 326
	if pick(x>>9, 3) == 0 {
		exp = pick(x, 50) - 25
	}
	if exp < 0 {
		append(inout out.buf, '-')
		exp = -exp
	}
	append(inout out.buf, u8('0'+exp/100), u8('0'+exp/10%10), u8('0'+exp%10))
	return out
}

nested :: proc(open, close: string, depth: int, inner: string) -> Text {
	out: Text
	for _ in 0..<depth {
		put(inout out, open)
	}
	put(inout out, inner)
	for _ in 0..<depth {
		put(inout out, close)
	}
	return out
}

vectors :: proc() {
	fmt.println("== invalid")
	failed := 0
	h := u64(0xcbf29ce484222325)
	for i in 0..<len(INVALID) {
		c := INVALID[i]
		v, err, _ := json.parse_string(c.text)
		ok := err != .None && v == nil && !json.is_valid(c.text) && (c.err == "" || c.err == name(err)) && broken(c.text) == 0
		h = fold_tokens(h, c.text)
		fmt.printf("%d %s %016x\n", i, name(err), h)
		if !ok {
			failed += 1
			fmt.println("  failed")
		}
	}

	fmt.println("== valid")
	for i in 0..<len(VALID) {
		fmt.printf("%d ", i)
		show(VALID[i])
		h = fold_tokens(h, VALID[i])
		fmt.printf("%016x\n", h)
		v, err, _ := json.parse_string(VALID[i])
		spaced, _ := json.unparse(v, SPACED)
		if i < 4 {
			fmt.println(spaced)
		}
		if err != .None || broken(VALID[i]) != 0 {
			failed += 1
			fmt.println("  failed")
		}
	}

	fmt.println("== floats")
	for i in 0..<len(FLOATS) {
		c := FLOATS[i]
		v, err, _ := json.parse_string(c[0], false)
		text, unparse_err := json.unparse(v)
		fmt.println(c[0], text, name(err), unparse_err == .None)
		as_null, _ := json.unparse(v, json.Marshal_Options{non_finite_as_null = true})
		if text != c[1] || err != .None || (unparse_err == .Non_Finite_Float) != (c[1] == "") || c[1] == "" && as_null != "null" {
			failed += 1
			fmt.println("  failed")
		}
	}

	fmt.println("== integers")
	for i in 0..<len(INTEGERS) {
		c := INTEGERS[i]
		v, err, _ := json.parse_string(c[0])
		text, _ := json.unparse(v)
		w, _, _ := json.parse_string(c[0], false)
		as_float, _ := json.unparse(w)
		fmt.println(c[0], text, as_float)
		if err != .None || c[1] != "" && text != c[1] {
			failed += 1
			fmt.println("  failed")
		}
	}
	fmt.println("vectors that failed:", failed)
}

// review_nesting_limit
nesting :: proc() {
	fmt.println("== nesting")
	SHAPES := [4][3]string{{"[", "]", "1"}, {`{"a":`, "}", "1"}, {`[{"a":`, "}]", "1"}, {"[", "]", ""}}
	DEPTHS := [6]int{1, 126, 128, 129, 500, 100_000}
	for shape in 0..<4 {
		for i in 0..<6 {
			depth := DEPTHS[i]
			if shape == 2 {
				depth /= 2
			}
			doc := nested(SHAPES[shape][0], SHAPES[shape][1], depth, SHAPES[shape][2])
			v, err, _ := json.parse_string(string(doc.buf[:]))
			text, _ := json.unparse(v)
			// Never closed.
			_, open_err, _ := json.parse_string(string(doc.buf[:depth*len(SHAPES[shape][0])]))
			fmt.printf("%d %d %s %v %016x %s\n", shape, depth, name(err), json.is_valid(string(doc.buf[:])), fold(0, text), name(open_err))
		}
	}
}

mutation :: proc() {
	fmt.println("== mutation")
	v, _, _ := json.parse_string(`{"list": [1, {"deep": [true, "x"]}], "name": "n", "gone": {"a": [[[]]]}}`)
	kept := json.clone_value(v)
	fmt.println(json.object_set(inout v, "new", json.Integer(5)), json.object_set(inout v, "name", json.string_value("other")))
	fmt.println(json.object_remove(inout v, "gone"), json.object_remove(inout v, "gone"), json.array_append(inout v, json.Null{}), json.length(v))
	#partial switch inout object in v {
	case json.Object:
		fmt.println(json.array_append(inout object["list"], json.Float(0.5)), json.array_append(inout object["list"], json.clone_value(kept)))
		fmt.println(json.object_set(inout object["list"], "no", json.Boolean(false)), json.length(object["list"]))
	}
	text, _ := json.unparse(v, SORTED)
	fmt.println(text)

	w, _, _ := json.parse_string(`[1, {"deep": [true, "x"]}, []]`)
	#partial switch inout list in w {
	case json.Array:
		fmt.println(json.object_set(inout list[1], "deep", json.string_value("quote \" \\ \x01 \xff \xed\xa0\x80 end")), json.array_append(inout list[2], json.Boolean(true)))
		list[0] = json.string_value("first")
	}
	text, _ = json.unparse(w, SORTED)
	fmt.println(text)
	fmt.println(json.equal(v, kept), json.equal(kept, kept))
	text, _ = json.unparse(kept, SORTED)
	fmt.println(text)

	// Not finite: of marshal_floats and marshal_non_finite_as_null.
	infinity := 1.0e308
	infinity *= 10
	NOT_FINITE := [3]f64{infinity, -infinity, infinity-infinity}
	for i in 0..<3 {
		list, _, _ := json.parse_string("[1]")
		fmt.print(json.array_append(inout list, json.Float(NOT_FINITE[i])), "")
		empty, err := json.unparse(list)
		as_null, null_err := json.unparse(list, json.Marshal_Options{non_finite_as_null = true})
		fmt.println(len(empty), err == .Non_Finite_Float, as_null, null_err == .None)
	}

	a, _, _ := json.parse_string(`{"a":[1,2],"b":null}`)
	OTHERS := [7]string{`{"b":null,"a":[1,2]}`, `{"a":[2,1],"b":null}`, `{"a":[1,2]}`, `{"a":[1,2],"c":null}`, `{"a":[1,2.0],"b":null}`, `[1,2]`, `{"a":[1,2],"b":false}`}
	for i in 0..<len(OTHERS) {
		b, _, _ := json.parse_string(OTHERS[i])
		fmt.print(json.equal(a, b), "")
	}
	fmt.println()
}

// Every document of one, two or three of these.
@(rodata)
WORDS := [?]string{"[", "]", "{", "}", ",", ":", `"a"`, `"`, `\`, "1", "0", "-", ".", "e", "null", " ", "\x00"}

short_documents :: proc() {
	fmt.println("== short documents")
	h := u64(0)
	valid := 0
	total := 1
	for length in 1..=3 {
		total *= len(WORDS)
		for i in 0..<total {
			doc: Text
			for n := total / len(WORDS); n > 0; n /= len(WORDS) {
				put(inout doc, WORDS[i/n%len(WORDS)])
			}
			s := string(doc.buf[:])
			if !deviates(s) {
				v, err, _ := json.parse_string(s)
				text, _ := json.unparse(v)
				h = fold_tokens(fold(fold(h, name(err)), text), s)
				if err == .None {
					valid += 1
				}
			}
			if i%500 == 499 || i == total-1 {
				fmt.printf("%d %d %d %016x\n", length, i, valid, h)
			}
		}
	}
}

// Every byte that can begin a character, and all that cannot, with what may and may not follow, read in a string and written from one.
utf8 :: proc() {
	fmt.println("== UTF-8")
	SECOND := [9]u8{0x22, 0x7f, 0x80, 0x8f, 0x90, 0x9f, 0xa0, 0xbf, 0xc0}
	h := u64(0)
	valid := 0
	for lead in 0x80..=0xff {
		for k in 0..<9 {
			for more in 0..<3 {
				doc: Text
				append(inout doc.buf, '"', u8(lead), SECOND[k])
				for _ in 0..<more {
					append(inout doc.buf, 0xbf)
				}
				text, _ := json.unparse(json.string_value(string(doc.buf[:])))
				append(inout doc.buf, '"')
				_, err, _ := json.parse_string(string(doc.buf[:]))
				h = fold(fold(h, text), name(err))
				if err == .None {
					valid += 1
				}
			}
		}
		if lead%16 == 15 {
			fmt.printf("%x %d %016x\n", lead, valid, h)
		}
	}
}

// Every character of the first planes, and some of the others, as the writer has it.
characters :: proc() {
	fmt.println("== characters")
	h := u64(0)
	for from := 0; from < 0x110000; from += 0x400 {
		doc: Text
		append(inout doc.buf, '"')
		for i in 0..<0x400 {
			c := from + i
			if c < ' ' || c == '"' || c == '\\' || c >= 0xd800 && c < 0xe000 || c >= 0x20000 && (c+from>>10)%64 != 0 {
				continue
			}
			switch {
			case c < 0x80:    append(inout doc.buf, u8(c))
			case c < 0x800:   append(inout doc.buf, u8(0xc0|c>>6), u8(0x80|c&0x3f))
			case c < 0x10000: append(inout doc.buf, u8(0xe0|c>>12), u8(0x80|c>>6&0x3f), u8(0x80|c&0x3f))
			case:             append(inout doc.buf, u8(0xf0|c>>18), u8(0x80|c>>12&0x3f), u8(0x80|c>>6&0x3f), u8(0x80|c&0x3f))
			}
		}
		append(inout doc.buf, '"')
		v, _, _ := json.parse_string(string(doc.buf[:]))
		text, _ := json.unparse(v)
		h = fold(h, text)
		if (from/0x400)%32 == 31 {
			fmt.printf("%x %016x\n", from, h)
		}
	}
}

floats :: proc() {
	fmt.println("== random floats")
	h := u64(0)
	wrong := 0
	for i in 0..<1200 {
		doc := random_float(u32(i)*7919 + 1)
		v, err, _ := json.parse_string(string(doc.buf[:]), false)
		text, unparse_err := json.unparse(v)
		h = fold(h, text)
		if i < 200 {
			fmt.println(string(doc.buf[:]), text)
		}
		if unparse_err == .None {
			again, _, _ := json.parse_string(text)
			if err != .None || !json.equal(v, again) {
				wrong += 1
			}
		}
		if i%100 == 99 {
			fmt.printf("%d %016x\n", i, h)
		}
	}

	// Powers of two, where the numbers below lie closer than those above, and their neighbours.
	step := 5e-324
	for i in 0..<2098 {
		if i%32 < 3 {
			NEAR := [3]f64{step, step*1.0000000000000002, step*0.9999999999999999}
			for k in 0..<3 {
				text, _ := json.unparse(json.Float(NEAR[k]))
				h = fold(h, text)
				again, _, _ := json.parse_string(text)
				if !json.equal(again, json.Float(NEAR[k])) {
					wrong += 1
				}
			}
		}
		step *= 2
		if i%100 == 99 {
			fmt.printf("%d %016x\n", i, h)
		}
	}

	// Halfway between two numbers, and a little to either side.
	x := u32(88172645)
	for i in 0..<200 {
		x = next(x)
		half := (u64(1)<<53 | u64(x)<<21 | 1)
		x = next(x)
		half |= u64(x) &~ 1
		half <<= uint(pick(x, 10))
		TAILS := [3]string{".0", ".00000000000000000000000000000000000001", ".5"}
		for k in 0..<4 {
			doc: Text
			digits: [24]u8
			n := 0
			for rest := half - u64(k/3); rest > 0; rest /= 10 {
				digits[n] = u8('0' + rest%10)
				n += 1
			}
			for n > 0 {
				n -= 1
				append(inout doc.buf, digits[n])
			}
			put(inout doc, TAILS[k%3] if k < 3 else ".99999999999999999999999999999999999999")
			v, _, _ := json.parse_string(string(doc.buf[:]))
			text, _ := json.unparse(v)
			h = fold(h, text)
		}
		if i%50 == 49 {
			fmt.printf("%d %016x\n", i, h)
		}
	}

	// The same in few digits, with an exponent: `w * 5^q` is an odd number of 54 bits.
	power := u64(5)
	for q in 1..=23 {
		first := (u64(1)<<53)/power + 1 | 1
		for k in 0..<4 {
			w := first + u64(2*k)
			if w*power >= 1<<54 {
				break
			}
			v, _, _ := json.parse_string(fmt.tprintf("%de%d", w, q))
			text, _ := json.unparse(v)
			fmt.println(w, q, text)
			if q > 4 {
				continue
			}
			w = (u64(1)<<53 | u64(2*k+1)) * power
			v, _, _ = json.parse_string(fmt.tprintf("%de-%d", w, q))
			text, _ = json.unparse(v)
			fmt.println(w, -q, text)
		}
		power *= 5
	}
	fmt.println("not read back:", wrong)
}

random_documents :: proc() {
	fmt.println("== random documents")
	h := u64(0)
	wrong, valid := 0, 0
	for i in 0..<400 {
		doc := random_document(u32(i)*104729+17, 1+i%60)
		s := string(doc.buf[:])
		if i < 260 {
			fmt.printf("%d ", i)
			show(s)
		}
		v, err, _ := json.parse_string(s)
		canonical, _ := json.unparse(v, SORTED)
		pretty, _ := json.unparse(v, SPACED)
		h = fold_tokens(fold(fold(fold(h, canonical), pretty), name(err)), s)
		if err == .None {
			valid += 1
		}
		if i%6 == 0 {
			wrong += broken(s)
		}
		if i%20 == 19 {
			fmt.printf("%d %d %016x\n", i, valid, h)
		}
	}
	fmt.println("wrong:", wrong)
}

damaged :: proc() {
	fmt.println("== damaged documents")
	NAMES := [8]string{"None", "Unexpected_Token", "Invalid_String", "Invalid_Number", "Expected_String_For_Object_Key", "Expected_Colon_After_Key", "Duplicate_Object_Key", "Max_Depth_Exceeded"}
	counts: [8]int
	h := u64(0)
	total, left_out, wrong := 0, 0, 0
	x := u32(2463534242)
	for i in 0..<16 {
		doc := random_document(u32(i)*7+5, 12)
		if i >= 12 {
			text := VALID[1+(i-12)*10]
			clear(inout doc.buf)
			put(inout doc, text)
		}
		n := len(doc.buf)
		// Cut off after every byte, then one byte changed, one more, one less.
		for step in 0..<n+140 {
			changed: Text
			if step < n {
				put(inout changed, string(doc.buf[:step]))
			} else {
				x = next(x)
				at := pick(x, n)
				x = next(x)
				damage := DAMAGE[pick(x, len(DAMAGE))]
				x = next(x)
				action := pick(x, 3)
				put(inout changed, string(doc.buf[:at]))
				if action < 2 {
					put(inout changed, damage)
				}
				put(inout changed, string(doc.buf[at:]) if action == 1 else string(doc.buf[at+1:]))
			}
			s := string(changed.buf[:])
			total += 1
			if deviates(s) {
				left_out += 1
				continue
			}
			v, err, _ := json.parse_string(s)
			if json.is_valid(s) != (err == .None) {
				wrong += 1
			}
			if step%16 == 0 {
				wrong += broken(s)
			}
			canonical, _ := json.unparse(v, SORTED)
			h = fold_tokens(fold(fold(h, name(err)), canonical), s)
			for k in 0..<8 {
				if NAMES[k] == name(err) {
					counts[k] += 1
				}
			}
			if step%32 == 31 {
				fmt.printf("%d %d %016x\n", i, step, h)
			}
		}
	}
	for k in 0..<8 {
		fmt.println(NAMES[k], counts[k])
	}
	fmt.println("documents:", total, "left out:", left_out, "wrong:", wrong)
}

main :: proc() {
	vectors()
	nesting()
	mutation()
	short_documents()
	utf8()
	characters()
	floats()
	random_documents()
	damaged()
}
