// Safe-Odin source annotations.
//
// `core:odin/parser` is reused unmodified, so the four annotations it does not know about (`in`,
// `inout`, `sink`, `unsafe`) are lifted out first: their tokens are blanked with spaces (keeping
// every byte offset intact) and recorded against the offset of the token they apply to.
package frontend

import "core:odin/tokenizer"

Mode :: enum u8 {
	None,
	In,    // shared borrow
	Inout, // exclusive mutable borrow
	Sink,  // ownership transfer
}

Annotation :: struct {
	mode: Mode,
	span: Span, // of the annotation keyword itself
}

Annotations :: struct {
	modes:         map[int]Annotation, // keyed by the offset of the annotated token
	unsafe_blocks: map[int]Span,       // keyed by the offset of the block's `{`
	arguments:     map[int]bool,       // offsets the type checker has accepted as call arguments
}

lift_annotations :: proc(path, src: string) -> (out: Annotations, blanked: string) {
	silent :: proc(pos: tokenizer.Pos, msg: string, args: ..any) {} // the real parse reports lexical errors

	t: tokenizer.Tokenizer
	t.flags = {.Insert_Semicolon}
	tokenizer.init(&t, src, path, silent)
	toks: [dynamic]tokenizer.Token
	for {
		tok := tokenizer.scan(&t)
		if tok.kind == .Comment { continue }
		append(&toks, tok)
		if tok.kind == .EOF { break }
	}

	bytes := make([]byte, len(src))
	copy(bytes, src)
	blank :: proc(bytes: []byte, tok: tokenizer.Token) {
		for i in tok.pos.offset..<tok.pos.offset+len(tok.text) {
			bytes[i] = ' '
		}
	}

	for tok, i in toks {
		if tok.kind == .EOF { break }
		prev := toks[i-1].kind if i > 0 else tokenizer.Token_Kind.Semicolon
		next := toks[i+1]
		mode := Mode.None
		#partial switch tok.kind {
		case .In:
			// Infix `in` always follows an operand, so after one of these it can only be a mode.
			#partial switch prev {
			case .Open_Paren, .Comma, .Colon: mode = .In
			}
		case .Ident:
			switch tok.text {
			case "inout": mode = .Inout
			case "sink":  mode = .Sink
			case "unsafe":
				#partial switch prev {
				case .Semicolon, .Open_Brace, .Close_Brace, .Colon, .Do, .Defer:
					if next.kind == .Open_Brace {
						blank(bytes, tok)
						out.unsafe_blocks[next.pos.offset] = Span{path, tok.pos.offset, tok.pos.offset+len(tok.text)}
					}
				}
				continue
			}
			if mode != .None && !mode_applies(prev, next.kind) {
				mode = .None
			}
		}
		if mode != .None {
			blank(bytes, tok)
			out.modes[next.pos.offset] = Annotation{mode, {path, tok.pos.offset, tok.pos.offset+len(tok.text)}}
		}
	}
	return out, string(bytes)
}

// `inout` and `sink` stay ordinary identifiers unless they sit where only a mode makes sense.
@(private)
mode_applies :: proc(prev, next: tokenizer.Token_Kind) -> bool {
	#partial switch prev {
	case .Open_Paren, .Comma, .Eq, .Return, .Open_Brace, .Colon, .Switch, .For:
	case:
		return false
	}
	#partial switch next {
	case .Ident:
		return true
	case .Open_Bracket, .Pointer, .Dollar, .Map, .Proc, .Struct, .Union, .Enum, .Distinct:
		return prev == .Colon || prev == .Open_Paren || prev == .Comma
	}
	return false
}
