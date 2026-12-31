package sema

import "core:odin/ast"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

@(private)
check_literal :: proc(ctx: ^Ctx, n: ^ast.Basic_Lit) -> ^Expr {
	e := bad(ctx, n)
	text := n.tok.text
	#partial switch n.tok.kind {
	case .Integer:
		clean, _ := strings.remove_all(text, "_")
		v, ok := strconv.parse_i128(clean)
		if !ok || v < 0 {
			err(ctx, n, "E0308", "integer literal is too large", "does not fit any integer type")
			return e
		}
		e.kind, e.type, e.int_val = .Const_Int, t_untyped_int, v
	case .Float:
		clean, _ := strings.remove_all(text, "_")
		v, ok := strconv.parse_f64(clean)
		if !ok {
			err(ctx, n, "E0308", "malformed float literal", "")
			return e
		}
		e.kind, e.type, e.flt_val = .Const_Float, t_untyped_float, v
	case .Rune:
		s, ok := text[1:len(text)-1], true
		r: rune
		size := 0
		if len(s) > 2 && s[0] == '\\' {
			// A numeric escape is the code point itself, not a byte of its encoding.
			r, size, ok = numeric_escape(s)
			ok &&= r <= utf8.MAX_RUNE && (r < 0xd800 || r > 0xdfff)
		} else {
			s, ok = unescape(s)
			r, size = utf8.decode_rune_in_string(s)
		}
		if !ok || size == 0 || size != len(s) {
			err(ctx, n, "E0308", "malformed rune literal", "")
			return e
		}
		e.kind, e.type, e.int_val = .Const_Int, t_untyped_rune, i128(r)
	case .String:
		s := text[1:len(text)-1]
		ok := true
		if text[0] == '"' { s, ok = unescape(s) }
		if !ok {
			err(ctx, n, "E0308", "malformed string literal", "invalid escape sequence")
			return e
		}
		e.kind, e.type, e.str_val = .Const_String, t_string, s
	case: unsupported(ctx, n, "this literal")
	}
	return e
}

// Reads `\xhh`, `\uhhhh`, `\Uhhhhhhhh` or `\ooo` at the start of `s`.
@(private)
numeric_escape :: proc(s: string) -> (r: rune, size: int, ok: bool) {
	first, digits, base := 2, 0, 16
	switch s[1] if len(s) > 1 else 0 {
	case 'x': digits = 2
	case 'u': digits = 4
	case 'U': digits = 8
	case '0'..='7': first, digits, base = 1, 3, 8
	case: return
	}
	if len(s) < first+digits { return }
	v, valid := strconv.parse_int(s[first:first+digits], base)
	return rune(v), first+digits, valid && (base == 16 || v <= 255)
}

@(private)
unescape :: proc(s: string) -> (out: string, ok: bool) {
	if strings.index_byte(s, '\\') < 0 { return s, true }
	b := strings.builder_make()
	for i := 0; i < len(s); i += 1 {
		if s[i] != '\\' {
			strings.write_byte(&b, s[i])
			continue
		}
		i += 1
		if i >= len(s) { return }
		switch s[i] {
		case 'n':  strings.write_byte(&b, '\n')
		case 't':  strings.write_byte(&b, '\t')
		case 'r':  strings.write_byte(&b, '\r')
		case 'a':  strings.write_byte(&b, 7)
		case 'b':  strings.write_byte(&b, 8)
		case 'f':  strings.write_byte(&b, 12)
		case 'v':  strings.write_byte(&b, 11)
		case 'e':  strings.write_byte(&b, 27)
		case '\\', '"', '\'': strings.write_byte(&b, s[i])
		case:
			r, size := numeric_escape(s[i-1:]) or_return
			if s[i] == 'u' || s[i] == 'U' { strings.write_rune(&b, r) } else { strings.write_byte(&b, u8(r)) }
			i += size-2
		}
	}
	return strings.to_string(b), true
}

int_range :: proc(t: ^Type) -> (lo, hi: i128) {
	if t.signed { return -(i128(1) << uint(t.bits-1)), (i128(1) << uint(t.bits-1)) - 1 }
	return 0, (i128(1) << uint(t.bits)) - 1
}

@(private)
fits :: proc(v: i128, t: ^Type) -> bool {
	lo, hi := int_range(t)
	return v >= lo && v <= hi
}
