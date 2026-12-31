package frontend

// The annotations that Safe Odin adds to Odin: `in`, `inout`, `sink` and `unsafe`. They are taken out
// of the tokens and noted by the offset of what they apply to, so that the parser is one for plain Odin.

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

@(private)
lift_annotations :: proc(path, src: string, toks: []Token) -> (out: Annotations, rest: [dynamic]Token) {
	found: Annotations
	left: [dynamic]Token
	for tok, i in toks {
		mode := Mode.None
		if i+1 < len(toks) {
			prev := toks[i-1].kind if i > 0 else Token_Kind.Semicolon
			next := toks[i+1]
			#partial switch tok.kind {
			case .In:
				// Infix `in` always follows an operand, so after one of these it can only be a mode.
				if prev == .Open_Paren || prev == .Comma || prev == .Colon || prev == .Eq || prev == .Open_Bracket { mode = .In }
			case .Ident:
				switch src[tok.start:tok.end] {
				case "inout": mode = .Inout if mode_applies(prev, next.kind, next.start > tok.end) else .None
				case "sink":  mode = .Sink if mode_applies(prev, next.kind, next.start > tok.end) else .None
				case "unsafe":
					if next.kind == .Open_Brace && starts_stmt(prev) {
						found.unsafe_blocks[next.start] = Span{path, tok.start, tok.end}
						continue
					}
				}
			}
			if mode != .None {
				found.modes[next.start] = Annotation{mode, Span{path, tok.start, tok.end}}
				continue
			}
		}
		append(inout left, tok)
	}
	return found, left
}

// Whether a statement can start after `prev`.
@(private="file")
starts_stmt :: proc(prev: Token_Kind) -> bool {
	#partial switch prev {
	case .Semicolon, .Open_Brace, .Close_Brace, .Colon, .Do, .Defer: return true
	}
	return false
}

// `inout` and `sink` stay ordinary identifiers unless they sit where only a mode makes sense.
@(private="file")
mode_applies :: proc(prev, next: Token_Kind, apart: bool) -> bool {
	#partial switch prev {
	case .Open_Paren, .Comma, .Eq, .Return, .Open_Brace, .Open_Bracket, .Colon, .Switch, .For:
	case: return false
	}
	#partial switch next {
	case .Ident:      return true
	case .Open_Paren: return apart // `sink(x)` calls something of that name
	case .Open_Bracket, .Pointer, .Dollar, .Map, .Proc, .Struct, .Union, .Enum, .Distinct:
		return prev == .Colon || prev == .Open_Paren || prev == .Comma
	}
	return false
}
