// What the harness of `tier2/base64` calls, by the real `core:encoding/base64`. The port differs from it in what it
// is given and what it gives back: options are structs, results own their memory, and a writer keeps its type.
package stock_base64

import real "core:encoding/base64"
import "core:io"

ENC_TABLE     := real.ENC_TABLE
ENC_URL_TABLE := real.ENC_URL_TABLE
DEC_TABLE     := real.DEC_TABLE
DEC_URL_TABLE := real.DEC_URL_TABLE

PADDING :: real.PADDING

IO_Error     :: io.Error
Decode_Error :: real.Decode_Error

Error :: union {
	IO_Error,
	Decode_Error,
}

Decode_Options :: struct { strict, no_padding, optional_padding: bool }
Encode_Options :: struct { no_padding: bool }

@(private)
decode_options :: proc(options: Decode_Options) -> (set: real.Decode_Options) {
	if options.strict           { set += {.Strict} }
	if options.no_padding       { set += {.No_Padding} }
	if options.optional_padding { set += {.Optional_Padding} }
	return
}

@(private)
encode_options :: proc(options: Encode_Options) -> real.Encode_Options {
	return {.No_Padding} if options.no_padding else {}
}

@(private)
error :: proc(err: real.Error) -> Error {
	#partial switch e in err {
	case io.Error:          return e
	case real.Decode_Error: return e
	}
	assert(err == nil)
	return nil
}

encode :: proc(data: []u8, ENC_TBL := ENC_TABLE, options := Encode_Options{}) -> string {
	encoded, err := real.encode(data, ENC_TBL, options = encode_options(options))
	assert(err == nil)
	return encoded
}

encode_into_buf :: proc(dst: []u8, data: []u8, ENC_TBL := ENC_TABLE, options := Encode_Options{}) -> (encoded: []u8, err: Error) {
	e: real.Error
	encoded, e = real.encode_into_buf(dst, data, ENC_TBL, encode_options(options))
	return encoded, error(e)
}

encoded_len :: proc(data: []u8, options := Encode_Options{}) -> int { return real.encoded_len(data, encode_options(options)) }

decode :: proc(data: string, DEC_TBL := DEC_TABLE, options := Decode_Options{}) -> (decoded: [dynamic]u8, err: Error) {
	bytes, e := real.decode(data, DEC_TBL, options = decode_options(options))
	defer delete(bytes)
	append(&decoded, ..bytes)
	return decoded, error(e)
}

decode_into_buf :: proc(dst: []u8, data: string, DEC_TBL := DEC_TABLE, options := Decode_Options{}) -> (decoded: []u8, err: Error) {
	e: real.Error
	decoded, e = real.decode_into_buf(dst, data, DEC_TBL, decode_options(options))
	return decoded, error(e)
}

decoded_len :: proc(data: string, DEC_TBL := DEC_TABLE, options := Decode_Options{}) -> (n: int, err: Decode_Error) {
	return real.decoded_len(data, DEC_TBL, decode_options(options))
}

@(private)
Bridge :: struct {
	w:     rawptr,
	write: proc(w: rawptr, p: []u8) -> (int, IO_Error),
}

@(private)
bridge_proc :: proc(stream_data: rawptr, mode: io.Stream_Mode, p: []u8, offset: i64, whence: io.Seek_From) -> (n: i64, err: io.Error) {
	b := (^Bridge)(stream_data)
	#partial switch mode {
	case .Write:
		written, e := b.write(b.w, p)
		return i64(written), e
	case .Query:
		return io.query_utility({.Write, .Query})
	}
	return 0, .Unsupported
}

encode_into :: proc(w: ^$W, write: proc(w: ^W, p: []u8) -> (int, IO_Error), data: []u8, ENC_TBL := ENC_TABLE, options := Encode_Options{}) -> IO_Error {
	b := Bridge{w, auto_cast write}
	return real.encode_into(io.Writer{bridge_proc, &b}, data, ENC_TBL, encode_options(options))
}

decode_into :: proc(w: ^$W, write: proc(w: ^W, p: []u8) -> (int, IO_Error), data: string, DEC_TBL := DEC_TABLE, options := Decode_Options{}) -> Error {
	b := Bridge{w, auto_cast write}
	return error(real.decode_into(io.Writer{bridge_proc, &b}, data, DEC_TBL, decode_options(options)))
}
