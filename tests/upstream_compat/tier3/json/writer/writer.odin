// Text from a value.
package writer

import "std:fmt"
import "std:strings"
import "strconv"
import "value"

Null    :: value.Null
Integer :: value.Integer
Float   :: value.Float
Boolean :: value.Boolean
Array   :: value.Array
Object  :: value.Object
Value   :: value.Value

clone_value   :: value.clone_value
equal         :: value.equal
string_value  :: value.string_value
object_set    :: value.object_set
object_remove :: value.object_remove
array_append  :: value.array_append
length        :: value.length

parse_f64 :: strconv.parse_f64
parse_i64 :: strconv.parse_i64

Marshal_Data_Error :: enum {
	None,
	Non_Finite_Float, // Infinity or NaN, which JSON cannot represent
}

Marshal_Options :: struct {
	// Use line breaks & tabs/spaces
	pretty: bool,

	// Use spaces for indentation instead of tabs
	use_spaces: bool,

	// Given use_spaces true, use this many spaces per indent level. 0 means 4 spaces.
	spaces: int,

	// Sort the members of objects by key, byte for byte. They are in the order they were added otherwise.
	sort_maps_by_key: bool,

	// Output `null` for an infinity or NaN, as JavaScript's `JSON.stringify` does, rather than returning `.Non_Finite_Float`.
	non_finite_as_null: bool,
}

// Formats value `v` back into an equivalent JSON string. An empty one if there is an error.
unparse :: proc(v: Value, opt := Marshal_Options{}) -> (data: String, err: Marshal_Data_Error) {
	b := strings.builder_make()
	if e := unparse_to_builder(inout b, v, opt); e != .None {
		return clone(""), e
	}
	return strings.finish(sink b), .None
}

// The same, added to `b`. What was written before an error stays.
unparse_to_builder :: proc(inout b: strings.Builder, v: Value, opt := Marshal_Options{}) -> Marshal_Data_Error {
	return write_value(inout b, v, opt, 0)
}

@(private)
write_value :: proc(inout b: strings.Builder, v: Value, opt: Marshal_Options, indentation: int) -> Marshal_Data_Error {
	switch x in v {
	case nil, Null:
		strings.write_string(inout b, "null")
	case Integer:
		fmt.append_int(inout b.buf, int(x))
	case Float:
		if x-x != 0 {
			if !opt.non_finite_as_null {
				return .Non_Finite_Float
			}
			strings.write_string(inout b, "null")
			return .None
		}
		strconv.write_f64(inout b, x)
	case Boolean:
		strings.write_string(inout b, "true" if x else "false")
	case String:
		write_quoted_json_string(inout b, x)
	case Array:
		strings.write_byte(inout b, '[')
		for i in 0..<len(x) {
			opt_write_iteration(inout b, opt, indentation+1, i == 0)
			if err := write_value(inout b, x[i], opt, indentation+1); err != .None {
				return err
			}
		}
		opt_write_end(inout b, opt, indentation, len(x) == 0, ']')
	case Object:
		strings.write_byte(inout b, '{')
		keys := make([dynamic]string, 0, len(x))
		for key, _ in x {
			append(inout keys, string(key))
		}
		if opt.sort_maps_by_key {
			sort(inout keys[:])
		}
		for key, i in keys {
			opt_write_iteration(inout b, opt, indentation+1, i == 0)
			write_quoted_json_string(inout b, key)
			strings.write_string(inout b, ": " if opt.pretty else ":")
			if err := write_value(inout b, x[key], opt, indentation+1); err != .None {
				return err
			}
		}
		opt_write_end(inout b, opt, indentation, len(x) == 0, '}')
	}
	return .None
}

// Heap sort: no recursion, and no order of the keys that makes it slow. No two keys are the same.
@(private)
sort :: proc(inout keys: []string) {
	for i := len(keys)/2 - 1; i >= 0; i -= 1 {
		sift_down(inout keys, i, len(keys))
	}
	for end := len(keys) - 1; end > 0; end -= 1 {
		keys[0], keys[end] = keys[end], keys[0]
		sift_down(inout keys, 0, end)
	}
}

@(private)
sift_down :: proc(inout keys: []string, from, end: int) {
	at := from
	for {
		child := 2*at + 1
		if child >= end {
			return
		}
		if child+1 < end && keys[child] < keys[child+1] {
			child += 1
		}
		if !(keys[at] < keys[child]) {
			return
		}
		keys[at], keys[child] = keys[child], keys[at]
		at = child
	}
}

// Writes string `str`, encoding and escaping the string's runes, according to the syntax rules of JSON.
// Runes are escaped only if they represent an unprintable or otherwise problematic character. Invalid UTF-8 bytes are
// represented with the Unicode replacement character.
write_quoted_json_string :: proc(inout b: strings.Builder, str: string) {
	strings.write_byte(inout b, '"')
	for at := 0; at < len(str); {
		from := at
		for at < len(str) && str[at] >= ' ' && str[at] < 0x7f && str[at] != '"' && str[at] != '\\' {
			at += 1
		}
		strings.write_string(inout b, str[from:at])
		if at < len(str) {
			r, size := strings.decode_rune(str[at:])
			write_json_escaped_rune(inout b, r)
			at += size
		}
	}
	strings.write_byte(inout b, '"')
}

@(private)
write_json_escaped_rune :: proc(inout b: strings.Builder, r: rune) {
	switch r {
	case '"':  strings.write_string(inout b, "\\\"")
	case '\\': strings.write_string(inout b, "\\\\")
	case 8:    strings.write_string(inout b, "\\b")
	case 12:   strings.write_string(inout b, "\\f")
	case '\n': strings.write_string(inout b, "\\n")
	case '\r': strings.write_string(inout b, "\\r")
	case '\t': strings.write_string(inout b, "\\t")
	case:
		c := u32(r)
		switch {
		case is_printable(c): strings.write_rune(inout b, r)
		case c <= 0xffff:     write_unit(inout b, c)
		case:
			// Encode as UTF-16 surrogate pair:  \u####\u####
			write_unit(inout b, 0xd800+(c-0x10000)>>10)
			write_unit(inout b, 0xdc00+(c-0x10000)&0x3ff)
		}
	}
}

@(private)
write_unit :: proc(inout b: strings.Builder, unit: u32) {
	strings.write_string(inout b, "\\u")
	fmt.append_uint(inout b.buf, u64(unit), 16, 4)
}

// Insert comma separation and write indentations
@(private)
opt_write_iteration :: proc(inout b: strings.Builder, opt: Marshal_Options, indentation: int, first_iteration: bool) {
	if !first_iteration {
		strings.write_byte(inout b, ',')
	}
	opt_write_line(inout b, opt, indentation)
}

// Write spacing and insert end byte
@(private)
opt_write_end :: proc(inout b: strings.Builder, opt: Marshal_Options, indentation: int, empty: bool, c: u8) {
	if !empty {
		opt_write_line(inout b, opt, indentation)
	}
	strings.write_byte(inout b, c)
}

// A new line and its indentation based on options
@(private)
opt_write_line :: proc(inout b: strings.Builder, opt: Marshal_Options, indentation: int) {
	if !opt.pretty {
		return
	}
	strings.write_byte(inout b, '\n')
	count := indentation
	if opt.use_spaces {
		count *= 4 if opt.spaces == 0 else opt.spaces
	}
	for _ in 0..<count {
		strings.write_byte(inout b, ' ' if opt.use_spaces else '\t')
	}
}
