// Cuts JSON (RFC 8259) into tokens. The text may come in pieces that end anywhere, inside of a token, an escape or a character:
// the tokens are the same. A token owns its text, so no piece has to be kept.
package lexer

import "std:strings"

Pos :: struct {
	offset: int, // in bytes, from 0
	line:   int, // from 1
	column: int, // in bytes, from 1
}

Error :: enum {
	None,

	// Tokenizing Errors
	Illegal_Character,
	Invalid_Number,
	String_Not_Terminated,
	Invalid_Escape,
	Control_Character,
	Invalid_Utf8,
	Lone_Surrogate,

	// Parsing Errors
	Unexpected_Token,
	Expected_String_For_Object_Key,
	Duplicate_Object_Key,
	Expected_Colon_After_Key,
	Max_Depth_Exceeded,
}

Token_Kind :: enum {
	Invalid,
	EOF,

	Null,
	False,
	True,

	Ident,

	Integer,
	Float,
	String,

	Colon,
	Comma,

	Open_Brace,
	Close_Brace,

	Open_Bracket,
	Close_Bracket,
}

Token :: struct {
	kind:    Token_Kind,
	pos:     Pos,    // where it starts
	text:    String, // what a string says, how a number or a word is written
	err:     Error,
	err_pos: Pos, // what is wrong with it: a bad escape, for one, not the string around it
}

@(private)
State :: enum u8 { Start, Byte_Order_Mark, Between, Word, Number, Text, Escape, Unicode, Failed }

@(private)
Part :: enum u8 { Minus, Integer, Fraction, Exponent_Sign, Exponent }

Tokenizer :: struct {
	offset, line, line_start: int,
	parse_integers:           bool,

	state: State,
	start: Pos,             // of the token
	buf:   strings.Builder, // its text so far
	err:   Error,
	mark:  Pos, // of the escape or the character, and later of the error

	// Numbers
	part:         Part,
	digits:       int, // in this part
	leading_zero: bool,
	malformed:    bool,

	// Strings
	continuation:  int, // bytes that this character still needs, the next one from `least` to `most`
	least, most:   u8,
	hex_digits:    int,
	code:          u32,
	surrogate:     u32, // the first half of a pair, or 0
	surrogate_pos: Pos,
}

make_tokenizer :: proc(parse_integers := true) -> Tokenizer {
	return Tokenizer{line = 1, parse_integers = parse_integers}
}

// Where the next byte is.
position :: proc(t: Tokenizer) -> Pos {
	return Pos{t.offset, t.line, t.offset-t.line_start+1}
}

// Reads on in `data` from `at`, up to the end of a token. False if the token may go on in the next piece, all of `data` has then been read.
// A token with an error is the last one: there is nothing but the same error after it.
next_token :: proc(inout t: Tokenizer, data: string, inout at: int) -> (token: Token, ok: bool) {
	for at < len(data) {
		c := data[at]
		switch t.state {
		case .Failed:
			return failed_token(t, .Invalid), true

		case .Start:
			t.state = .Between
			if c == 0xef {
				t.state = .Byte_Order_Mark
				t.start = position(t)
				skip(inout t, inout at)
			}

		case .Byte_Order_Mark:
			if c != (0xbb if t.offset == 1 else 0xbf) {
				return fail_token(inout t, .Invalid, .Illegal_Character), true
			}
			skip(inout t, inout at)
			if t.offset == 3 {
				t.state = .Between
			}

		case .Between:
			switch c {
			case ' ', '\t', '\r':
				skip(inout t, inout at)
			case '\n':
				skip(inout t, inout at)
				t.line += 1
				t.line_start = t.offset
			case ',': return single(inout t, inout at, .Comma), true
			case ':': return single(inout t, inout at, .Colon), true
			case '{': return single(inout t, inout at, .Open_Brace), true
			case '}': return single(inout t, inout at, .Close_Brace), true
			case '[': return single(inout t, inout at, .Open_Bracket), true
			case ']': return single(inout t, inout at, .Close_Bracket), true
			case '"':
				t.start = position(t)
				t.state = .Text
				skip(inout t, inout at)
			case 'A'..='Z', 'a'..='z', '_':
				t.start = position(t)
				t.state = .Word
			case '-', '0'..='9':
				t.start = position(t)
				t.state = .Number
				t.part = .Minus
				t.digits, t.leading_zero, t.malformed = 0, false, false
				if c == '-' {
					strings.write_byte(inout t.buf, c)
					skip(inout t, inout at)
				} else {
					t.part = .Integer
				}
			case:
				t.start = position(t)
				return fail_token(inout t, .Invalid, .Illegal_Character), true
			}

		case .Word:
			if !is_alphanum(c) {
				return end_word(inout t), true
			}
			strings.write_byte(inout t.buf, c)
			skip(inout t, inout at)

		case .Number:
			if !scan_number(inout t, c) {
				return end_number(inout t), true
			}
			strings.write_byte(inout t.buf, c)
			skip(inout t, inout at)

		case .Text:
			if t.continuation == 0 && t.surrogate == 0 {
				end := plain_run_end(data, at)
				if end > at {
					strings.write_string(inout t.buf, data[at:end])
					t.offset += end - at
					at = end
					continue
				}
			}
			if t.continuation == 0 && c == '"' && t.surrogate == 0 {
				skip(inout t, inout at)
				return end_token_of(inout t, .String), true
			}
			if err := scan_text(inout t, c); err != .None {
				return fail(inout t, .String, err), true
			}
			skip(inout t, inout at)

		case .Escape, .Unicode:
			if err := scan_escape(inout t, c); err != .None {
				return fail(inout t, .String, err), true
			}
			skip(inout t, inout at)
		}
	}
	return Token{}, false
}

// There are no more pieces: what was left open, or `.EOF`.
last_token :: proc(inout t: Tokenizer) -> Token {
	switch t.state {
	case .Failed:          return failed_token(t, .Invalid)
	case .Byte_Order_Mark: return fail_token(inout t, .Invalid, .Illegal_Character)
	case .Word:            return end_word(inout t)
	case .Number:          return end_number(inout t)
	case .Text, .Escape, .Unicode: return fail_token(inout t, .String, .String_Not_Terminated)
	case .Start, .Between:
	}
	return Token{kind = .EOF, pos = position(t)}
}

// All tokens, up to `.EOF` or the first error.
tokenize :: proc(chunks: []string, parse_integers := true) -> [dynamic]Token {
	out: [dynamic]Token
	t := make_tokenizer(parse_integers)
	for chunk in chunks {
		for at := 0; at < len(chunk); {
			token, ok := next_token(inout t, chunk, inout at)
			if !ok {
				break
			}
			failed := token.err != .None
			append(inout out, sink token)
			if failed {
				return out
			}
		}
	}
	for {
		token := last_token(inout t)
		done := token.err != .None || token.kind == .EOF
		append(inout out, sink token)
		if done {
			return out
		}
	}
}

@(private)
skip :: proc(inout t: Tokenizer, inout at: int) {
	t.offset += 1
	at += 1
}

@(private)
single :: proc(inout t: Tokenizer, inout at: int, kind: Token_Kind) -> Token {
	t.start = position(t)
	skip(inout t, inout at)
	return Token{kind = kind, pos = t.start}
}

@(private)
end_token_of :: proc(inout t: Tokenizer, kind: Token_Kind) -> Token {
	t.state = .Between
	text := t.buf
	t.buf = strings.builder_make()
	return Token{kind = kind, pos = t.start, text = strings.finish(sink text)}
}

// Something is wrong at `mark`.
@(private)
fail :: proc(inout t: Tokenizer, kind: Token_Kind, err: Error) -> Token {
	t.state = .Failed
	t.err = err
	t.buf = strings.builder_make()
	return failed_token(t, kind)
}

// Something is wrong with the token as a whole.
@(private)
fail_token :: proc(inout t: Tokenizer, kind: Token_Kind, err: Error) -> Token {
	t.mark = t.start
	return fail(inout t, kind, err)
}

@(private)
failed_token :: proc(t: Tokenizer, kind: Token_Kind) -> Token {
	return Token{kind = kind, pos = t.start, err = t.err, err_pos = t.mark}
}

@(private)
is_alphanum :: proc(c: u8) -> bool {
	switch c {
	case 'A'..='Z', 'a'..='z', '0'..='9', '_': return true
	}
	return false
}

@(private)
end_word :: proc(inout t: Tokenizer) -> Token {
	kind := Token_Kind.Ident
	switch strings.to_string(t.buf) {
	case "null":  kind = .Null
	case "false": kind = .False
	case "true":  kind = .True
	}
	return end_token_of(inout t, kind)
}

// Whether `c` belongs to the number. As upstream, it takes all that looks like one, and says at the end if it is.
@(private)
scan_number :: proc(inout t: Tokenizer, c: u8) -> bool {
	if c >= '0' && c <= '9' {
		if t.part == .Minus {
			t.part = .Integer
		}
		if t.part == .Exponent_Sign {
			t.part = .Exponent
		}
		if t.part == .Integer && t.digits == 0 {
			t.leading_zero = c == '0'
		}
		t.digits += 1
		return true
	}
	switch t.part {
	case .Integer, .Fraction:
		if c == '.' && t.part == .Integer {
			end_part(inout t)
			t.part = .Fraction
			return true
		}
		if c == 'e' || c == 'E' {
			end_part(inout t)
			t.part = .Exponent_Sign
			return true
		}
	case .Exponent_Sign:
		if c == '+' || c == '-' {
			t.part = .Exponent
			return true
		}
	case .Minus, .Exponent:
	}
	return false
}

@(private)
end_part :: proc(inout t: Tokenizer) {
	if t.digits == 0 || t.part == .Integer && t.leading_zero && t.digits > 1 {
		t.malformed = true
	}
	t.digits = 0
}

@(private)
end_number :: proc(inout t: Tokenizer) -> Token {
	if t.part == .Minus {
		return fail_token(inout t, .Invalid, .Illegal_Character)
	}
	kind := Token_Kind.Integer if t.part == .Integer && t.parse_integers else Token_Kind.Float
	end_part(inout t)
	if t.malformed {
		return fail_token(inout t, kind, .Invalid_Number)
	}
	return end_token_of(inout t, kind)
}

@(private)
plain_run_end :: proc(s: string, from: int) -> int {
	i := from
	for i < len(s) && s[i] >= ' ' && s[i] < 0x80 && s[i] != '"' && s[i] != '\\' {
		i += 1
	}
	return i
}

// One byte of a string that is neither its end nor in an escape. Sets `mark` if there is something wrong with it.
@(private)
scan_text :: proc(inout t: Tokenizer, c: u8) -> Error {
	if t.continuation > 0 {
		if c < t.least || c > t.most {
			return .Invalid_Utf8
		}
		strings.write_byte(inout t.buf, c)
		t.continuation -= 1
		t.least, t.most = 0x80, 0xbf
		return .None
	}
	if t.surrogate != 0 && c != '\\' {
		t.mark = t.surrogate_pos
		return .Lone_Surrogate
	}
	t.mark = position(t)
	if c == '\\' {
		t.state = .Escape
		return .None
	}
	if c < ' ' {
		return .Control_Character
	}
	// The ranges leave out what is longer than it has to be, surrogates, and what is above U+10FFFF.
	t.least, t.most = 0x80, 0xbf
	switch c {
	case 0xc2..=0xdf:
		t.continuation = 1
	case 0xe0..=0xef:
		t.continuation = 2
		if c == 0xe0 {
			t.least = 0xa0
		}
		if c == 0xed {
			t.most = 0x9f
		}
	case 0xf0..=0xf4:
		t.continuation = 3
		if c == 0xf0 {
			t.least = 0x90
		}
		if c == 0xf4 {
			t.most = 0x8f
		}
	case:
		return .Invalid_Utf8
	}
	strings.write_byte(inout t.buf, c)
	return .None
}

// One byte after a backslash.
@(private)
scan_escape :: proc(inout t: Tokenizer, c: u8) -> Error {
	if t.state == .Escape {
		if t.surrogate != 0 && c != 'u' {
			t.mark = t.surrogate_pos
			return .Lone_Surrogate
		}
		x := c
		switch c {
		case '"', '\\', '/':
		case 'b': x = 8
		case 'f': x = 12
		case 'n': x = '\n'
		case 'r': x = '\r'
		case 't': x = '\t'
		case 'u':
			t.state = .Unicode
			t.hex_digits, t.code = 0, 0
			return .None
		case:
			return .Invalid_Escape
		}
		strings.write_byte(inout t.buf, x)
		t.state = .Text
		return .None
	}

	digit: u8
	switch c {
	case '0'..='9': digit = c - '0'
	case 'a'..='f': digit = c - 'a' + 10
	case 'A'..='F': digit = c - 'A' + 10
	case:           return .Invalid_Escape
	}
	t.code = t.code<<4 | u32(digit)
	t.hex_digits += 1
	if t.hex_digits < 4 {
		return .None
	}

	t.state = .Text
	low := t.code >= 0xdc00 && t.code < 0xe000
	high := t.code >= 0xd800 && t.code < 0xdc00
	switch {
	case t.surrogate != 0:
		if !low {
			t.mark = t.surrogate_pos
			return .Lone_Surrogate
		}
		strings.write_rune(inout t.buf, rune(0x10000+(t.surrogate-0xd800)<<10+(t.code-0xdc00)))
		t.surrogate = 0
	case low:
		return .Lone_Surrogate
	case high:
		t.surrogate = t.code
		t.surrogate_pos = t.mark
	case:
		strings.write_rune(inout t.buf, rune(t.code))
	}
	return .None
}
