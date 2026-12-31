// JSON as RFC 8259 has it, and nothing else: no comments, no trailing commas, no second member of the same name.
// The names are those of Odin's `core:encoding/json`.
//
//	value, err, pos := json.parse_string(text)
//	json.object_set(inout value, "seen", json.Boolean(true))
//	text, _ := json.unparse(value, json.Marshal_Options{pretty = true})
package json

import "lexer"
import "writer"

Null    :: writer.Null
Integer :: writer.Integer
Float   :: writer.Float
Boolean :: writer.Boolean
Array   :: writer.Array
Object  :: writer.Object
Value   :: writer.Value

clone_value   :: writer.clone_value
equal         :: writer.equal
string_value  :: writer.string_value
object_set    :: writer.object_set
object_remove :: writer.object_remove
array_append  :: writer.array_append
length        :: writer.length

Marshal_Data_Error       :: writer.Marshal_Data_Error
Marshal_Options          :: writer.Marshal_Options
unparse                  :: writer.unparse
unparse_to_builder       :: writer.unparse_to_builder
write_quoted_json_string :: writer.write_quoted_json_string

Pos            :: lexer.Pos
Error          :: lexer.Error
Token          :: lexer.Token
Token_Kind     :: lexer.Token_Kind
Tokenizer      :: lexer.Tokenizer
make_tokenizer :: lexer.make_tokenizer
next_token     :: lexer.next_token
last_token     :: lexer.last_token
tokenize       :: lexer.tokenize

// How deep arrays and objects nest. Reading, writing, comparing and dropping a value all recurse that deep.
MAX_DEPTH :: 128

@(private)
Parser :: struct {
	tok:        Tokenizer,
	chunks:     []string,
	chunk, at:  int, // what is read next
	curr_token: Token,
	prev_comma: bool, // the token before was a comma
	depth:      int,
	max_depth:  int,
	err_pos:    Pos,
}

// One value and white space around it; a byte order mark before it is skipped. If there is an error, the value is nil and `pos` says where it is.
// With `parse_integers`, a number without `.` and `e` is an `Integer`, which wraps to 64 bits if it is too large. All others are a `Float`,
// rounded correctly, or an infinity if they are too large.
parse_string :: proc(data: string, parse_integers := true, max_depth := MAX_DEPTH) -> (value: Value, err: Error, pos: Pos) {
	chunks := [1]string{data}
	return parse_chunks(chunks[:], parse_integers, max_depth)
}

parse_bytes :: proc(data: []u8, parse_integers := true, max_depth := MAX_DEPTH) -> (value: Value, err: Error, pos: Pos) {
	return parse_string(string(data), parse_integers, max_depth)
}

// The same for a document in pieces, which may be cut anywhere.
parse_chunks :: proc(chunks: []string, parse_integers := true, max_depth := MAX_DEPTH) -> (value: Value, err: Error, pos: Pos) {
	p := Parser{tok = make_tokenizer(parse_integers), chunks = chunks, max_depth = max_depth}
	advance_token(inout p)

	v, e := parse_value(inout p)
	if e == .None && p.curr_token.kind != .EOF {
		e = unexpected(inout p, .Unexpected_Token)
	}
	if e != .None {
		return nil, e, p.err_pos
	}
	return v, .None, Pos{}
}

is_valid :: proc(data: string, max_depth := MAX_DEPTH) -> bool {
	_, err, _ := parse_string(data, true, max_depth)
	return err == .None
}

@(private)
advance_token :: proc(inout p: Parser) {
	p.prev_comma = p.curr_token.kind == .Comma
	for p.chunk < len(p.chunks) {
		token, ok := next_token(inout p.tok, p.chunks[p.chunk], inout p.at)
		if ok {
			p.curr_token = token
			return
		}
		p.chunk += 1
		p.at = 0
	}
	p.curr_token = last_token(inout p.tok)
}

@(private)
unexpected :: proc(inout p: Parser, err: Error) -> Error {
	p.err_pos = p.curr_token.pos
	return err
}

// A number or string that is not one. What is no token at all is an unexpected one, as upstream has it.
@(private)
token_error :: proc(inout p: Parser) -> Error {
	#partial switch p.curr_token.kind {
	case .Invalid, .EOF: return .None
	}
	p.err_pos = p.curr_token.err_pos
	return p.curr_token.err
}

@(private)
allow_token :: proc(inout p: Parser, kind: Token_Kind) -> bool {
	if p.curr_token.kind == kind {
		advance_token(inout p)
		return true
	}
	return false
}

// A comma before the closing token is an error.
@(private)
expect_closing_token :: proc(inout p: Parser, kind: Token_Kind) -> Error {
	if p.prev_comma || p.curr_token.kind != kind {
		return unexpected(inout p, .Unexpected_Token)
	}
	advance_token(inout p)
	return .None
}

@(private)
take_text :: proc(inout p: Parser) -> String {
	text := p.curr_token.text
	p.curr_token.text = clone("")
	return text
}

@(private)
parse_value :: proc(inout p: Parser) -> (value: Value, err: Error) {
	if e := token_error(inout p); e != .None {
		return nil, e
	}
	#partial switch p.curr_token.kind {
	case .Null:
		advance_token(inout p)
		return Null{}, .None
	case .False:
		advance_token(inout p)
		return Boolean(false), .None
	case .True:
		advance_token(inout p)
		return Boolean(true), .None

	case .Integer:
		i := writer.parse_i64(p.curr_token.text)
		advance_token(inout p)
		return Integer(i), .None
	case .Float:
		f := writer.parse_f64(p.curr_token.text)
		advance_token(inout p)
		return Float(f), .None

	case .String:
		text := take_text(inout p)
		advance_token(inout p)
		return text, .None

	case .Open_Brace, .Open_Bracket:
		if p.depth >= p.max_depth {
			return nil, unexpected(inout p, .Max_Depth_Exceeded)
		}
		is_object := p.curr_token.kind == .Open_Brace
		advance_token(inout p)
		p.depth += 1
		v, e := parse_object(inout p) if is_object else parse_array(inout p)
		p.depth -= 1
		return v, e
	}
	return nil, unexpected(inout p, .Unexpected_Token)
}

@(private)
parse_array :: proc(inout p: Parser) -> (value: Value, err: Error) {
	array: Array
	for p.curr_token.kind != .Close_Bracket {
		elem, e := parse_value(inout p)
		if e != .None {
			return nil, e
		}
		append(inout array, sink elem)
		if !allow_token(inout p, .Comma) {
			break
		}
	}
	if e := expect_closing_token(inout p, .Close_Bracket); e != .None {
		return nil, e
	}
	return array, .None
}

@(private)
parse_object :: proc(inout p: Parser) -> (value: Value, err: Error) {
	obj: Object
	for p.curr_token.kind != .Close_Brace {
		if e := token_error(inout p); e != .None {
			return nil, e
		}
		if p.curr_token.kind != .String {
			return nil, unexpected(inout p, .Expected_String_For_Object_Key)
		}
		key := take_text(inout p)
		key_pos := p.curr_token.pos
		advance_token(inout p)
		if !allow_token(inout p, .Colon) {
			return nil, unexpected(inout p, .Expected_Colon_After_Key)
		}
		elem, e := parse_value(inout p)
		if e != .None {
			return nil, e
		}
		if key in obj {
			p.err_pos = key_pos
			return nil, .Duplicate_Object_Key
		}
		obj[key] = elem
		if !allow_token(inout p, .Comma) {
			break
		}
	}
	if e := expect_closing_token(inout p, .Close_Brace); e != .None {
		return nil, e
	}
	return obj, .None
}
