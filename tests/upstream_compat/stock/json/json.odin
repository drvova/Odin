// What the harness of `tier3` calls, by the real `core:encoding/json`: strict, and with `parse_integers` as the port has it.
package stock_json

import "core:strings"
import real "core:encoding/json"

Null    :: real.Null
Integer :: real.Integer
Float   :: real.Float
Boolean :: real.Boolean
Array   :: real.Array
Object  :: real.Object
Value   :: real.Value
Pos     :: real.Pos

Token_Kind         :: real.Token_Kind
Marshal_Data_Error :: real.Marshal_Data_Error
Marshal_Options    :: real.Marshal_Options

clone_value :: proc(v: Value) -> Value { return real.clone_value(v) }

// The port says more exactly what is wrong with a string. Upstream has one word for all of it.
Error :: enum {
	None,
	Illegal_Character,
	Invalid_Number,
	String_Not_Terminated,
	Invalid_Escape,
	Control_Character,
	Invalid_Utf8,
	Lone_Surrogate,
	Unexpected_Token,
	Expected_String_For_Object_Key,
	Duplicate_Object_Key,
	Expected_Colon_After_Key,
	Max_Depth_Exceeded,
}

error_of :: proc(err: real.Error) -> Error {
	switch err {
	case .None:                                                return .None
	case .Illegal_Character:                                   return .Illegal_Character
	case .Invalid_Number:                                      return .Invalid_Number
	case .String_Not_Terminated, .Invalid_String, .Invalid_Rune: return .String_Not_Terminated
	case .Unexpected_Token:                                    return .Unexpected_Token
	case .Expected_String_For_Object_Key:                      return .Expected_String_For_Object_Key
	case .Duplicate_Object_Key:                                return .Duplicate_Object_Key
	case .Expected_Colon_After_Key:                            return .Expected_Colon_After_Key
	case .Max_Depth_Exceeded:                                  return .Max_Depth_Exceeded
	case .EOF, .Invalid_Allocator, .Out_Of_Memory:
	}
	panic("an error that the port does not have")
}

// Upstream gives no position.
parse_string :: proc(data: string, parse_integers := true) -> (value: Value, err: Error, pos: Pos) {
	v, e := real.parse_string(data, .JSON, parse_integers)
	return v, error_of(e), Pos{}
}

// Upstream reads whole documents only.
parse_chunks :: proc(chunks: []string, parse_integers := true) -> (value: Value, err: Error, pos: Pos) {
	return parse_string(strings.concatenate(chunks), parse_integers)
}

// Upstream's `is_valid` does not look for members of the same name. Else it has to agree with `parse`.
is_valid :: proc(data: string) -> bool {
	v, err := real.parse_string(data, .JSON, true)
	real.destroy_value(v)
	assert(real.is_valid(transmute([]u8)data, .JSON) == (err == .None || err == .Duplicate_Object_Key))
	return err == .None
}

Token :: struct {
	kind: Token_Kind,
	pos:  Pos,
	text: string,
	err:  Error,
}

tokenize :: proc(chunks: []string, parse_integers := true) -> [dynamic]Token {
	data := strings.concatenate(chunks)
	t := real.make_tokenizer(data, .JSON, parse_integers)
	out: [dynamic]Token
	for {
		tok, err := real.get_token(&t)
		token := Token{kind = tok.kind, pos = tok.pos}
		#partial switch tok.kind {
		case .EOF:
			// To upstream, a zero byte is an end too.
			if tok.pos.offset < len(data) {
				token.kind, err = .Invalid, .Illegal_Character
			} else {
				err = .None
			}
		case .String:
			token.text, _ = real.unquote_string(tok, .JSON)
		case .Null, .False, .True, .Ident, .Integer, .Float:
			token.text = tok.text
		}
		token.err = error_of(err)
		append(&out, token)
		if token.err != .None || token.kind == .EOF {
			return out
		}
	}
}

// `marshal` and `unparse` are two ways to the same text.
unparse :: proc(v: Value, opt := Marshal_Options{}) -> (data: string, err: Marshal_Data_Error) {
	text, e := real.unparse(v, opt)
	marshalled, m := real.marshal(v, opt)
	unparse_error, _ := e.(Marshal_Data_Error)
	marshal_error, _ := m.(Marshal_Data_Error)
	assert(unparse_error == marshal_error && (e != nil || text == string(marshalled)))
	return text, unparse_error
}

string_value :: proc(s: string) -> Value { return strings.clone(s) }

object_set :: proc(value: ^Value, key: string, elem: Value) -> bool {
	object := (&value.(Object)) or_return
	if key in object {
		object[key] = elem
	} else {
		object[strings.clone(key)] = elem
	}
	return true
}

object_remove :: proc(value: ^Value, key: string) -> bool {
	object := (&value.(Object)) or_return
	(key in object) or_return
	delete_key(object, key)
	return true
}

array_append :: proc(value: ^Value, elem: Value) -> bool {
	array := (&value.(Array)) or_return
	append(array, elem)
	return true
}

length :: proc(value: Value) -> int {
	#partial switch x in value {
	case Array:  return len(x)
	case Object: return len(x)
	}
	return 0
}

equal :: proc(a, b: Value) -> bool {
	switch x in a {
	case Null:
		_, ok := b.(Null)
		return ok
	case Integer:
		y, ok := b.(Integer)
		return ok && x == y
	case Float:
		y, ok := b.(Float)
		return ok && x == y
	case Boolean:
		y, ok := b.(Boolean)
		return ok && x == y
	case String:
		y, ok := b.(String)
		return ok && x == y
	case Array:
		y, ok := b.(Array)
		if !ok || len(x) != len(y) { return false }
		for elem, i in x { if !equal(elem, y[i]) { return false } }
		return true
	case Object:
		y, ok := b.(Object)
		if !ok || len(x) != len(y) { return false }
		for key, elem in x { if key not_in y || !equal(elem, y[key]) { return false } }
		return true
	}
	return b == nil
}

@(private)
String :: real.String
