package frontend

import "std:fmt"
import "std:strings"

Token_Kind :: enum u8 {
	EOF, Ident, Integer, Float, Imag, Rune, String,

	Eq, Not, Hash, At, Dollar, Pointer, Question,
	Add, Sub, Mul, Quo, Mod, Mod_Mod, And, Or, Xor, And_Not, Shl, Shr, Cmp_And, Cmp_Or,
	Add_Eq, Sub_Eq, Mul_Eq, Quo_Eq, Mod_Eq, Mod_Mod_Eq, And_Eq, Or_Eq, Xor_Eq, And_Not_Eq, Shl_Eq, Shr_Eq, Cmp_And_Eq, Cmp_Or_Eq,
	Increment, Decrement, Arrow_Right, Undef,
	Cmp_Eq, Not_Eq, Lt, Gt, Lt_Eq, Gt_Eq,
	Open_Paren, Close_Paren, Open_Bracket, Close_Bracket, Open_Brace, Close_Brace,
	Colon, Semicolon, Period, Comma, Ellipsis, Range_Half, Range_Full,

	Import, Foreign, Package, Typeid, When, Where, If, Else, For, Switch, In, Not_In, Do, Case, Break, Continue, Fallthrough,
	Defer, Return, Proc, Struct, Union, Enum, Bit_Set, Bit_Field, Map, Dynamic, Auto_Cast, Cast, Transmute, Distinct, Using,
	Context, Or_Else, Or_Return, Or_Break, Or_Continue, Asm, Matrix,
}

Token :: struct {
	kind:         Token_Kind,
	newline:      bool, // the `;` that the end of a line stands for
	start, end:   int,  // byte offsets
	line, column: int,
}

Problem_Kind :: enum u8 {
	Syntax,
	Unsupported, // parses, but Safe Odin does not support it; the type checker reports it with the rest
	Unreadable,  // Safe Odin does not support it, and it was not even read
}

Problem :: struct { kind: Problem_Kind, start, end: int, text: String }

// The whole file as tokens, without comments.
@(private)
Lexer :: struct {
	src:        string,
	at:         int,
	line:       int,
	line_start: int,
	ends:       bool, // a line break here ends the statement
	tokens:     [dynamic]Token,
	tags:       [dynamic]string, // the lines that start with `#+`
	problems:   [dynamic]Problem,
}

@(private)
lex :: proc(src: string) -> Lexer {
	l := Lexer{src = src, line = 1}
	check_encoding(inout l)
	if strings.has_prefix(src, "\ufeff") { l.at = 3 }
	for {
		skip_blank(inout l)
		start, line, column := l.at, l.line, l.at-l.line_start+1
		if l.at >= len(src) {
			if l.ends { append(inout l.tokens, Token{.Semicolon, true, start, start, line, column}) }
			append(inout l.tokens, Token{.EOF, false, start, start, line, column})
			return l
		}
		if skip_comment(inout l) { continue }
		if src[start] == '\\' {
			// The statement goes on in the next line.
			l.ends = false
			l.at += 1
			skip_blank(inout l)
			if l.line == line { lex_error(inout l, l.at, "expected a newline after \\") }
			continue
		}
		if src[start] == '\n' {
			append(inout l.tokens, Token{.Semicolon, true, start, start+1, line, column})
			next_line(inout l)
			l.ends = false
			continue
		}
		kind, ok := scan(inout l)
		if !ok { continue }
		append(inout l.tokens, Token{kind, false, start, l.at, line, column})
		#partial switch kind {
		case .Ident, .Context, .Typeid, .Break, .Continue, .Fallthrough, .Return, .Integer, .Float, .Imag, .Rune, .String, .Undef,
			.Question, .Pointer, .Close_Paren, .Close_Bracket, .Close_Brace, .Increment, .Decrement, .Not, .Or_Return, .Or_Break,
			.Or_Continue:
			l.ends = true
		case: l.ends = false
		}
	}
}

@(private="file")
lex_error :: proc(inout l: Lexer, at: int, sink text: String) { append(inout l.problems, Problem{.Syntax, at, at+1, text}) }

@(private="file")
MAX_ILLEGAL :: 20

@(private="file")
check_encoding :: proc(inout l: Lexer) {
	for at := 0; at < len(l.src); {
		if len(l.problems) >= MAX_ILLEGAL { return } // no text at all
		r, size := strings.decode_rune(l.src[at:])
		switch {
		case r == 0: lex_error(inout l, at, "illegal character NUL")
		case r >= 0x80 && size == 1: lex_error(inout l, at, "illegal UTF-8 encoding")
		case r == 0xfeff && at > 0:  lex_error(inout l, at, "illegal byte order mark")
		}
		at += size
	}
}

// The byte `ahead` of the current one, or 0 after the end.
@(private="file")
look :: proc(l: Lexer, ahead := 0) -> u8 { return l.src[l.at+ahead] if l.at+ahead < len(l.src) else 0 }

// Over the line break at the current place.
@(private="file")
next_line :: proc(inout l: Lexer) {
	l.at += 1
	l.line += 1
	l.line_start = l.at
}

@(private="file")
skip_blank :: proc(inout l: Lexer) {
	for {
		switch look(l) {
		case ' ', '\t', '\r': l.at += 1
		case '\n':
			if l.ends { return }
			next_line(inout l)
		case: return
		}
	}
}

// A comment, or a line for the build system.
@(private="file")
skip_comment :: proc(inout l: Lexer) -> bool {
	start := l.at
	switch {
	case look(l) == '/' && look(l, 1) == '/' || look(l) == '#' && look(l, 1) == '!':
		for l.at < len(l.src) && l.src[l.at] != '\n' { l.at += 1 }
		return true
	case look(l) == '#' && look(l, 1) == '+':
		for l.at < len(l.src) && l.src[l.at] != '\n' {
			if look(l) == '/' && (look(l, 1) == '/' || look(l, 1) == '*') { break }
			l.at += 1
		}
		append(inout l.tags, l.src[start+2:l.at])
		return true
	case look(l) == '/' && look(l, 1) == '*':
		depth := 1
		l.at += 2
		for l.at < len(l.src) {
			switch {
			case look(l) == '\n': next_line(inout l)
			case look(l) == '/' && look(l, 1) == '*':
				depth += 1
				l.at += 2
			case look(l) == '*' && look(l, 1) == '/':
				depth -= 1
				l.at += 2
				if depth == 0 { return true }
			case: l.at += 1
			}
		}
		lex_error(inout l, start, "comment not terminated")
		return true
	}
	return false
}

@(private)
is_letter :: proc(c: u8) -> bool { return c == '_' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' }

@(private)
is_digit :: proc(c: u8) -> bool { return c >= '0' && c <= '9' }

// Takes the next character if it is `c`.
@(private="file")
eat :: proc(inout l: Lexer, c: u8) -> bool {
	if look(l) != c || l.at >= len(l.src) { return false }
	l.at += 1
	return true
}

// Of an operator that can have `=` behind it.
@(private="file")
or_assign :: proc(inout l: Lexer, plain, assign: Token_Kind) -> Token_Kind { return assign if eat(inout l, '=') else plain }

@(private="file")
scan :: proc(inout l: Lexer) -> (kind: Token_Kind, ok: bool) {
	c := look(l)
	start := l.at
	if is_letter(c) {
		for is_letter(look(l)) || is_digit(look(l)) { l.at += 1 }
		return keyword(l.src[start:l.at]), true
	}
	if is_digit(c) || c == '.' && is_digit(look(l, 1)) { return scan_number(inout l), true }
	l.at += 1
	switch c {
	case '"', '`': return scan_string(inout l, c), true
	case '\'':     return scan_rune(inout l), true
	case '@':      return .At, true
	case '$':      return .Dollar, true
	case '?':      return .Question, true
	case '^':      return .Pointer, true
	case ';':      return .Semicolon, true
	case ',':      return .Comma, true
	case ':':      return .Colon, true
	case '(':      return .Open_Paren, true
	case ')':      return .Close_Paren, true
	case '[':      return .Open_Bracket, true
	case ']':      return .Close_Bracket, true
	case '{':      return .Open_Brace, true
	case '}':      return .Close_Brace, true
	case '#':      return .Hash, true
	case '=':      return or_assign(inout l, .Eq, .Cmp_Eq), true
	case '!':      return or_assign(inout l, .Not, .Not_Eq), true
	case '*':      return or_assign(inout l, .Mul, .Mul_Eq), true
	case '/':      return or_assign(inout l, .Quo, .Quo_Eq), true
	case '~':      return or_assign(inout l, .Xor, .Xor_Eq), true
	case '.':
		if !eat(inout l, '.') { return .Period, true }
		if eat(inout l, '<') { return .Range_Half, true }
		return or_assign(inout l, .Ellipsis, .Range_Full), true
	case '%':
		if eat(inout l, '%') { return or_assign(inout l, .Mod_Mod, .Mod_Mod_Eq), true }
		return or_assign(inout l, .Mod, .Mod_Eq), true
	case '+':
		if eat(inout l, '+') { return .Increment, true }
		return or_assign(inout l, .Add, .Add_Eq), true
	case '-':
		if eat(inout l, '-') { return .Undef if eat(inout l, '-') else .Decrement, true }
		if eat(inout l, '>') { return .Arrow_Right, true }
		return or_assign(inout l, .Sub, .Sub_Eq), true
	case '<':
		if eat(inout l, '<') { return or_assign(inout l, .Shl, .Shl_Eq), true }
		return or_assign(inout l, .Lt, .Lt_Eq), true
	case '>':
		if eat(inout l, '>') { return or_assign(inout l, .Shr, .Shr_Eq), true }
		return or_assign(inout l, .Gt, .Gt_Eq), true
	case '&':
		if eat(inout l, '~') { return or_assign(inout l, .And_Not, .And_Not_Eq), true }
		if eat(inout l, '&') { return or_assign(inout l, .Cmp_And, .Cmp_And_Eq), true }
		return or_assign(inout l, .And, .And_Eq), true
	case '|':
		if eat(inout l, '|') { return or_assign(inout l, .Cmp_Or, .Cmp_Or_Eq), true }
		return or_assign(inout l, .Or, .Or_Eq), true
	}
	r, size := strings.decode_rune(l.src[start:])
	l.at = start + size
	if len(l.problems) == 0 { lex_error(inout l, start, fmt.aprintf("illegal character '%c'", r)) }
	return .EOF, false
}

@(private="file")
scan_string :: proc(inout l: Lexer, quote: u8) -> Token_Kind {
	start := l.at - 1
	triple := look(l) == quote && look(l, 1) == quote
	if triple { l.at += 2 }
	for l.at < len(l.src) {
		c := look(l)
		if c == '\n' {
			if quote == '"' && !triple { break }
			next_line(inout l)
			continue
		}
		l.at += 1
		if c == '\\' && quote == '"' { scan_escape(inout l) }
		if c != quote { continue }
		if !triple { return .String }
		if look(l) == quote && look(l, 1) == quote {
			l.at += 2
			return .String
		}
	}
	lex_error(inout l, start, "Triple-quote multi-line string literal not terminated" if triple else "String literal not terminated")
	return .String
}

@(private="file")
scan_rune :: proc(inout l: Lexer) -> Token_Kind {
	start := l.at - 1
	before := len(l.problems)
	count := 0
	for {
		c := look(l)
		if c == '\n' || l.at >= len(l.src) {
			lex_error(inout l, start, "rune literal not terminated")
			return .Rune
		}
		if c == '\'' { break }
		if c == '\\' {
			l.at += 1
			scan_escape(inout l)
		} else {
			_, size := strings.decode_rune(l.src[l.at:])
			l.at += size
		}
		count += 1
	}
	l.at += 1
	if count != 1 && len(l.problems) == before { lex_error(inout l, start, "illegal rune literal") }
	return .Rune
}

// What follows a backslash.
@(private="file")
scan_escape :: proc(inout l: Lexer) {
	start := l.at
	count, base, most := 0, 16, 0x10ffff
	switch look(l) {
	case 'a', 'b', 'e', 'f', 'n', 't', 'v', 'r', '\\', '\'', '"':
		l.at += 1
		return
	case '0', '1', '2', '3', '4', '5', '6', '7': count, base, most = 3, 8, 255
	case 'x': count, most = 2, 255
	case 'u': count = 4
	case 'U': count = 8
	case:
		lex_error(inout l, start, "unknown escape sequence" if l.at < len(l.src) else "escape sequence was not terminated")
		return
	}
	if base == 16 { l.at += 1 }
	x := 0
	for _ in 0..<count {
		digit := digit_value(look(l))
		if digit >= base {
			lex_error(inout l, l.at, "illegal character in escape sequence")
			return
		}
		x = x*base + digit
		l.at += 1
	}
	if x > most { lex_error(inout l, start, "escape sequence is an invalid Unicode code point") }
}

@(private="file")
digit_value :: proc(c: u8) -> int {
	switch {
	case is_digit(c):          return int(c - '0')
	case c >= 'a' && c <= 'f': return int(c-'a') + 10
	case c >= 'A' && c <= 'F': return int(c-'A') + 10
	}
	return 16
}

// Takes digits below `base` and `_`, and counts the digits.
@(private="file")
digits :: proc(inout l: Lexer, base: int) -> int {
	n := 0
	for ; digit_value(look(l)) < base || look(l) == '_'; l.at += 1 {
		if look(l) != '_' { n += 1 }
	}
	return n
}

@(private="file")
scan_number :: proc(inout l: Lexer) -> Token_Kind {
	if look(l) == '0' {
		base := 0
		what := ""
		switch look(l, 1) {
		case 'b': base, what = 2, "illegal binary integer"
		case 'o': base, what = 8, "illegal octal integer"
		case 'd': base, what = 10, "illegal decimal integer"
		case 'z': base, what = 12, "illegal dozenal integer"
		case 'x': base, what = 16, "illegal hexadecimal integer"
		case 'h':
			l.at += 2
			n := digits(inout l, 16)
			if n != 4 && n != 8 && n != 16 { lex_error(inout l, l.at, "invalid hexadecimal floating-point number, expected 4, 8, or 16 digits") }
			return .Float
		}
		if base != 0 {
			l.at += 2
			if digits(inout l, base) == 0 || digits(inout l, 16) > 0 { lex_error(inout l, l.at, String(what)) }
			return .Integer
		}
	}
	kind := Token_Kind.Integer
	digits(inout l, 10)
	if look(l) == '.' && look(l, 1) != '.' {
		kind = .Float
		l.at += 1
		digits(inout l, 10)
	}
	if look(l) == 'e' || look(l) == 'E' {
		kind = .Float
		l.at += 1
		if look(l) == '+' || look(l) == '-' { l.at += 1 }
		if digits(inout l, 10) == 0 || digits(inout l, 16) > 0 { lex_error(inout l, l.at, "illegal floating-point exponent") }
	}
	switch look(l) {
	case 'i', 'j', 'k':
		l.at += 1
		return .Imag
	}
	return kind
}

@(private="file")
keyword :: proc(s: string) -> Token_Kind {
	switch s {
	case "import":      return .Import
	case "foreign":     return .Foreign
	case "package":     return .Package
	case "typeid":      return .Typeid
	case "when":        return .When
	case "where":       return .Where
	case "if":          return .If
	case "else":        return .Else
	case "for":         return .For
	case "switch":      return .Switch
	case "in":          return .In
	case "not_in":      return .Not_In
	case "do":          return .Do
	case "case":        return .Case
	case "break":       return .Break
	case "continue":    return .Continue
	case "fallthrough": return .Fallthrough
	case "defer":       return .Defer
	case "return":      return .Return
	case "proc":        return .Proc
	case "struct":      return .Struct
	case "union":       return .Union
	case "enum":        return .Enum
	case "bit_set":     return .Bit_Set
	case "bit_field":   return .Bit_Field
	case "map":         return .Map
	case "dynamic":     return .Dynamic
	case "auto_cast":   return .Auto_Cast
	case "cast":        return .Cast
	case "transmute":   return .Transmute
	case "distinct":    return .Distinct
	case "using":       return .Using
	case "context":     return .Context
	case "or_else":     return .Or_Else
	case "or_return":   return .Or_Return
	case "or_break":    return .Or_Break
	case "or_continue": return .Or_Continue
	case "asm":         return .Asm
	case "matrix":      return .Matrix
	}
	return .Ident
}
