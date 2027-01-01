// The one way to write a file. Which token goes on which line is the author's choice, as are single
// blank lines and comments; everything between them is decided here, from the tokens and the tree alone.
// Nothing depends on the spaces that were there before, so what comes out is left alone the next time.
package frontend

import "std:fmt"
import "std:strings"
import "syntax"

// Lines next to each other are aligned unless one is longer than the other by more than this.
@(private="file") MAX_PADDING :: 12

// What the tree knows about a token that its kind does not tell.
@(private="file")
Role :: enum u8 {
	None,
	Spaced, Tight, // an operator, with and without spaces around it
	Prefix,        // one with a single operand, after it
	Suffix,        // `^` after what it dereferences
	Mode,          // `in`, `inout` or `sink` in front of a parameter or an argument
	Case_Colon,
	Literal, // braces around values, without spaces inside
	Fields,  // braces around the declaration of fields or variants
}

// What lines next to each other are aligned at.
@(private="file")
Anchor :: enum u8 { None, Type, Value, Body, Constant }

// A token, or a comment.
@(private="file")
Item :: struct {
	token:      int, // -1: a comment
	start, end: int,
	breaks:     int,  // line breaks before it
	joined:     bool, // the last of them had a `\` in front
}

@(private="file")
Line :: struct {
	start, end: int, // in `Formatter.out`
	indent:     int,
	blank:      bool, // an empty line before it
	joined:     bool, // needs a `\` at the end
	tall:       bool, // something in it has line breaks of its own
	anchor:     Anchor,
	column:     int, // where padding for the anchor goes
	comment:    int, // where the comment at its end starts, or -1
}

@(private="file")
Formatter :: struct {
	src:      string,
	tokens:   [dynamic]Token,
	roles:    [dynamic]Role,
	anchors:  [dynamic]Anchor, // at a token that would have to come first in its line
	aligned:  [dynamic]int,    // the token before which such a line is padded
	matching: [dynamic]int,    // the other bracket, or -1
	heads:    [dynamic]bool,   // in the head of a statement, where every `;` counts
	items:    [dynamic]Item,
	cases:    [dynamic]bool, // for each item: a `case`, or a comment right above one
	lines:    [dynamic]Line,
	out:      strings.Builder,
}

// The text of a file as it should be. Reports why there is none if the file cannot be read.
format :: proc(inout sink: Sink, path, display, src: string) -> (text: String, ok: bool) {
	add_source(inout sink, path, display, src)
	lexed := lex(src)
	if refuse_all(inout sink, path, sink lexed.problems) { return "", false }
	annotations, rest := lift_annotations(path, src, lexed.tokens[:])
	parsed := parse_tokens(sink rest, src)
	if refuse_all(inout sink, path, sink parsed.problems) { return "", false }

	f := Formatter{src = src, tokens = lexed.tokens}
	n := len(f.tokens)
	f.roles = make([dynamic]Role, n)
	f.anchors = make([dynamic]Anchor, n)
	f.aligned = make([dynamic]int, n)
	f.matching = make([dynamic]int, n)
	f.heads = make([dynamic]bool, n)
	match_brackets(inout f)
	for at in annotations.modes { f.roles[previous(f, token_at(f, at))] = .Mode }
	read_tree(inout f, parsed.tree)
	read_tokens(inout f)
	collect_items(inout f)
	write_lines(inout f)
	result := pad(f)
	if !same_program(src, result) {
		error(inout sink, "E0001", Span{path, 0, 1}, "this file cannot be formatted without changing what it says; this is a bug in the formatter", "left as it was")
		return "", false
	}
	return result, true
}

// Something that is only not supported can be written nicely all the same, as long as it was read.
@(private="file")
refuse_all :: proc(inout sink: Sink, path: string, sink problems: [dynamic]Problem) -> bool {
	any := false
	for x in problems {
		if x.kind == .Unsupported { continue }
		any = true
		if x.kind == .Syntax {
			error(inout sink, "E0001", Span{path, x.start, x.end}, clone(x.text), "syntax error")
		} else {
			error(inout sink, "E0658", Span{path, x.start, x.end}, fmt.aprintf("%s: cannot be formatted by Safe Odin yet", x.text), "unsupported")
		}
	}
	return any
}

// ---- What the tokens are.

// The first token that does not start before `offset`.
@(private="file")
token_at :: proc(f: Formatter, offset: int) -> int {
	low, high := 0, len(f.tokens)-1
	for low < high {
		middle := (low + high) / 2
		if f.tokens[middle].start < offset { low = middle + 1 } else { high = middle }
	}
	return next_real(f, low)
}

// Line breaks are tokens too, but not here.
@(private="file")
next_real :: proc(f: Formatter, at: int) -> int {
	i := at
	for i < len(f.tokens)-1 && f.tokens[i].newline { i += 1 }
	return i
}

@(private="file")
previous :: proc(f: Formatter, at: int) -> int {
	i := at - 1
	for i > 0 && f.tokens[i].newline { i -= 1 }
	return max(i, 0)
}

// The kind of the token before `at`, which is a semicolon if the statement ended there.
@(private="file")
before :: proc(f: Formatter, at: int) -> Token_Kind { return f.tokens[at-1].kind if at > 0 else .Semicolon }

@(private="file")
is_opening :: proc(k: Token_Kind) -> bool { return k == .Open_Paren || k == .Open_Bracket || k == .Open_Brace }

@(private="file")
is_closing :: proc(k: Token_Kind) -> bool { return k == .Close_Paren || k == .Close_Bracket || k == .Close_Brace }

@(private="file")
match_brackets :: proc(inout f: Formatter) {
	open: [dynamic]int
	for i in 0..<len(f.tokens) {
		f.matching[i] = -1
		if is_opening(f.tokens[i].kind) { append(inout open, i) }
		if is_closing(f.tokens[i].kind) && len(open) > 0 {
			other := open[len(open)-1]
			pop(inout open)
			f.matching[i] = other
			f.matching[other] = i
		}
	}
}

// Operators that belong closer together than what is around them lose their spaces: `a*b + c`, `f(x, i+1)`.
// This is how gofmt does it, too. A node comes after everything in it, so one pass goes up and one down.
@(private="file")
Shape :: struct {
	depth:         int,
	sums, factors: bool, // whether there are such operators in it, outside of parentheses
}

@(private="file")
level_of :: proc(op: Op) -> int {
	#partial switch op {
	case .Range_Half, .Range_Full: return 6
	case .Mul, .Quo, .Mod, .Mod_Mod, .And, .And_Not, .Shl, .Shr: return 5
	case .Add, .Sub, .Or, .Xor: return 4
	case .Cmp_And: return 2
	case .Cmp_Or:  return 1
	}
	return 3
}

@(private="file")
read_tree :: proc(inout f: Formatter, t: syntax.Tree) {
	shapes := make([dynamic]Shape, len(t.nodes))
	for node, i in t.nodes {
		shapes[i].depth = 1
		x, is_binary := node.data.(syntax.Binary_Expr)
		if !is_binary { continue }
		level := level_of(x.op)
		_, nested := t.nodes[x.left].data.(syntax.Binary_Expr)
		sums, factors := level == 4, level == 5
		if nested {
			sums ||= shapes[x.left].sums
			factors ||= shapes[x.left].factors
		}
		_, nested = t.nodes[x.right].data.(syntax.Binary_Expr)
		if nested {
			sums ||= shapes[x.right].sums
			factors ||= shapes[x.right].factors
		}
		shapes[i].sums = sums
		shapes[i].factors = factors
	}
	for i := len(t.nodes) - 1; i > 0; i -= 1 {
		read_node(inout f, t, t.nodes[i], i, inout shapes)
	}
}

// Everything in the list counts as nested one deeper if there is more than one of it.
@(private="file")
set_depths :: proc(inout shapes: [dynamic]Shape, t: syntax.Tree, l: List, depth: int) {
	for i in 0..<l.count { shapes[t.links[l.first+i]].depth = depth if l.count == 1 else depth+1 }
}

@(private="file")
read_node :: proc(inout f: Formatter, t: syntax.Tree, node: syntax.Node, at: int, inout shapes: [dynamic]Shape) {
	depth := shapes[at].depth
	#partial switch x in node.data {
	case syntax.Binary_Expr:
		op := token_at(f, t.nodes[x.left].end)
		level := level_of(x.op)
		if op_of(f.tokens[op].kind) == x.op {
			tightest: int = 4 if depth > 1 else 5 if shapes[at].sums && shapes[at].factors else 6
			f.roles[op] = .Spaced if level < tightest else .Tight
		}
		same := false
		if left, is_binary := t.nodes[x.left].data.(syntax.Binary_Expr); is_binary { same = level_of(left.op) == level }
		shapes[x.left].depth = depth if same else depth+1
		shapes[x.right].depth = depth + 1
	case syntax.Unary_Expr:     shapes[x.expr].depth = depth
	case syntax.Paren_Expr:     shapes[x.expr].depth = max(depth-1, 1)
	case syntax.Selector_Expr:  shapes[x.expr].depth = depth
	case syntax.Type_Assertion: shapes[x.expr].depth = depth
	case syntax.Or_Return_Expr: shapes[x.expr].depth = depth
	case syntax.Type_Cast:      shapes[x.expr].depth = depth
	case syntax.Deref_Expr:
		shapes[x.expr].depth = depth
		f.roles[token_at(f, node.end-1)] = .Suffix
	case syntax.Index_Expr:
		shapes[x.expr].depth = depth
		shapes[x.index].depth = depth + 1
	case syntax.Slice_Expr:
		shapes[x.expr].depth = depth
		shapes[x.low].depth = depth + 1
		shapes[x.high].depth = depth + 1
		colon := token_at(f, t.nodes[x.low if x.low != 0 else x.expr].end)
		if x.low == 0 { colon = next_real(f, colon+1) }
		if f.tokens[colon].kind == .Colon { f.roles[colon] = .Tight }
	case syntax.Array_Type: shapes[x.len].depth = depth + 1
	case syntax.Call_Expr:
		shapes[x.expr].depth = depth
		set_depths(inout shapes, t, x.args, depth)
	case syntax.Ternary_If_Expr:
		shapes[x.x].depth = depth + 1
		shapes[x.cond].depth = depth + 1
		shapes[x.y].depth = depth + 1
		question := token_at(f, t.nodes[x.cond].end)
		if f.tokens[question].kind == .Question {
			f.roles[question] = .Spaced
			f.roles[token_at(f, t.nodes[x.x].end)] = .Spaced
		}
	case syntax.Ternary_When_Expr:
		shapes[x.x].depth = depth + 1
		shapes[x.cond].depth = depth + 1
		shapes[x.y].depth = depth + 1
	case syntax.Or_Else_Expr:
		shapes[x.x].depth = depth + 1
		shapes[x.y].depth = depth + 1
	case syntax.Comp_Lit:
		set_depths(inout shapes, t, x.elems, 1)
		set_braces(inout f, node, .Literal)
		anchor_values(inout f, t, x.elems)
	case syntax.Field_Value: shapes[x.value].depth = depth
	case syntax.Return_Stmt: set_depths(inout shapes, t, x.results, 1)
	case syntax.Assign_Stmt: set_depths(inout shapes, t, x.rhs, 1)

	case syntax.Union_Type: set_braces(inout f, node, .Fields)
	case syntax.Enum_Type:
		set_braces(inout f, node, .Fields)
		anchor_values(inout f, t, x.fields)
	case syntax.Struct_Type:
		set_braces(inout f, node, .Fields)
		for i in 0..<x.fields.count {
			n := t.links[x.fields.first+i]
			field, _ := t.nodes[n].data.(syntax.Field)
			if n != 0 && field.names.count > 0 { anchor(inout f, t.nodes[n].start, t.nodes[field.type].start, .Type) }
		}

	case syntax.Case_Clause:
		colon := token_at(f, node.start) + 1
		if x.list.count > 0 { colon = token_at(f, t.nodes[t.links[x.list.first+x.list.count-1]].end) }
		if f.tokens[colon].kind != .Colon { return }
		f.roles[colon] = .Case_Colon
		if x.body.count > 0 { anchor(inout f, node.start, f.tokens[next_real(f, colon+1)].start, .Body) }
	case syntax.If_Stmt:          set_head(inout f, t, node, x.body)
	case syntax.For_Stmt:         set_head(inout f, t, node, x.body)
	case syntax.Range_Stmt:       set_head(inout f, t, node, x.body)
	case syntax.Switch_Stmt:      set_head(inout f, t, node, x.body)
	case syntax.Type_Switch_Stmt: set_head(inout f, t, node, x.body)
	case syntax.Value_Decl:
		set_depths(inout shapes, t, x.values, 1)
		if x.is_mutable || x.values.count == 0 { return }
		if x.type != 0 {
			colon := token_at(f, t.nodes[x.type].end)
			if f.tokens[colon].kind == .Colon { f.roles[colon] = .Spaced }
			return
		}
		colon := token_at(f, t.nodes[t.links[x.names.first+x.names.count-1]].end)
		last := t.nodes[t.links[x.values.first+x.values.count-1]].end
		if f.tokens[colon].line != f.tokens[previous(f, token_at(f, last))].line { return }
		anchor(inout f, node.start, f.tokens[colon].start, .Constant)
	}
}

// Marks the braces at the end of `node`.
@(private="file")
set_braces :: proc(inout f: Formatter, node: syntax.Node, role: Role) {
	close := token_at(f, node.end-1)
	if f.tokens[close].kind != .Close_Brace || f.matching[close] < 0 { return }
	f.roles[close] = role
	f.roles[f.matching[close]] = role
}

@(private="file")
anchor_values :: proc(inout f: Formatter, t: syntax.Tree, l: List) {
	for i in 0..<l.count {
		n := t.links[l.first+i]
		x, is_pair := t.nodes[n].data.(syntax.Field_Value)
		if !is_pair { continue }
		// Only if the line has nothing after it.
		last := token_at(f, t.nodes[x.value].end)
		if f.tokens[last].kind == .Comma { last = next_real(f, last+1) }
		if f.tokens[last].kind != .Close_Brace && f.tokens[last].line == f.tokens[previous(f, last)].line { continue }
		anchor(inout f, t.nodes[n].start, f.tokens[token_at(f, t.nodes[x.field].end)].start, .Value)
	}
}

// If the token at `first` starts a line, that line is aligned at `column`.
@(private="file")
anchor :: proc(inout f: Formatter, first, column: int, kind: Anchor) {
	at := token_at(f, first)
	f.anchors[at] = kind
	f.aligned[at] = token_at(f, column)
}

@(private="file")
set_head :: proc(inout f: Formatter, t: syntax.Tree, node: syntax.Node, body: Node_Id) {
	for i := token_at(f, node.start); i < len(f.tokens) && f.tokens[i].start < t.nodes[body].start; i += 1 { f.heads[i] = true }
}

// Whether an operand can end with this token.
@(private="file")
ends_operand :: proc(f: Formatter, at: int) -> bool {
	if at < 0 || f.roles[at] == .Mode { return false }
	#partial switch f.tokens[at].kind {
	case .Ident, .Integer, .Float, .Imag, .Rune, .String, .Undef, .Context, .Typeid, .Close_Paren, .Close_Bracket, .Close_Brace,
		.Question, .Or_Return: return true
	case .Pointer: return f.roles[at] == .Suffix
	}
	return false
}

// The roles that the tree said nothing about: those of tokens alone, and in code that is not supported.
@(private="file")
read_tokens :: proc(inout f: Formatter) {
	for i in 0..<len(f.tokens) {
		k := f.tokens[i].kind
		#partial switch k {
		case .At:
			if f.tokens[i+1].kind == .Open_Paren {
				for j in i+1..<f.matching[i+1] { if f.tokens[j].kind == .Eq { f.roles[j] = .Tight } }
			}
		case .Open_Brace:
			if before(f, i) == .Proc && f.matching[i] >= 0 {
				f.roles[i] = .Literal
				f.roles[f.matching[i]] = .Literal
			}
		}
		if f.roles[i] != .None { continue }
		#partial switch k {
		case .Eq, .Add_Eq, .Sub_Eq, .Mul_Eq, .Quo_Eq, .Mod_Eq, .Mod_Mod_Eq, .And_Eq, .Or_Eq, .Xor_Eq, .And_Not_Eq, .Shl_Eq, .Shr_Eq,
			.Cmp_And_Eq, .Cmp_Or_Eq, .Arrow_Right: f.roles[i] = .Spaced
		case .Not, .Hash, .At, .Dollar, .Pointer: f.roles[i] = .Prefix
		case .Range_Half, .Range_Full:            f.roles[i] = .Tight
		case .Ellipsis: f.roles[i] = .Tight if ends_operand(f, i-1) else .Prefix
		case .Quo:
			special := before(f, i) == .Typeid || i > 1 && f.tokens[i-2].kind == .Dollar
			f.roles[i] = .Tight if special else .Spaced
		case .Add, .Sub, .Xor, .And: f.roles[i] = .Spaced if ends_operand(f, i-1) else .Prefix
		case .Mul, .Mod, .Mod_Mod, .Or, .And_Not, .Shl, .Shr, .Cmp_And, .Cmp_Or, .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq:
			f.roles[i] = .Spaced
		}
	}
	// `a - -b`, not `a--b`; and then the same around both.
	for i in 1..<len(f.tokens)-1 {
		if f.roles[i] != .Tight || op_of(f.tokens[i].kind) == .None || f.roles[i+1] != .Prefix { continue }
		#partial switch f.tokens[i].kind {
		case .Range_Half, .Range_Full, .Ellipsis, .Quo:
			if f.tokens[i].kind == .Quo && f.tokens[i+1].kind != .Dollar && f.tokens[i+1].kind != .Pointer { f.roles[i] = .Spaced }
		case: f.roles[i] = .Spaced
		}
	}
}

// ---- Lines.

// Tokens and comments in one list, with the line breaks before them. Drops every `;` that a line break stands for.
@(private="file")
collect_items :: proc(inout f: Formatter) {
	at := 3 if strings.has_prefix(f.src, "\ufeff") else 0
	open: [dynamic]int
	for i in 0..<len(f.tokens) {
		t := f.tokens[i]
		if t.newline { continue }
		item := Item{token = i, start = t.start, end = t.end}
		collect_comments(inout f, inout item, at, t.start)
		at = t.end
		if t.kind == .EOF { return }
		if is_closing(t.kind) && len(open) > 0 { pop(inout open) }
		in_block := len(open) == 0 || f.tokens[open[len(open)-1]].kind == .Open_Brace && f.roles[open[len(open)-1]] == .None
		if is_opening(t.kind) { append(inout open, i) }
		if t.kind == .Semicolon && in_block && item.breaks == 0 && is_needless(f, i) { continue }
		append(inout f.items, item)
	}
}

// Whether the line break after a `;` ends the statement as well.
@(private="file")
is_needless :: proc(f: Formatter, at: int) -> bool {
	next := f.tokens[at+1]
	if f.heads[at] || at == 0 || !ends_line(f.src[f.tokens[at].end:next.start], next.kind == .EOF) { return false }
	#partial switch next.kind {
	case .Open_Brace, .Else, .Where: return false // would go on with the statement
	}
	#partial switch f.tokens[at-1].kind {
	case .Break, .Continue, .Fallthrough, .Return, .Increment, .Decrement, .Or_Break, .Or_Continue: return true
	}
	return f.tokens[at-1].kind != .Pointer && f.roles[at-1] != .Mode && ends_operand(f, at-1)
}

// Whether the lexer sees a line break between two tokens: one that is neither in a comment nor behind a `\`.
@(private="file")
ends_line :: proc(between: string, at_end: bool) -> bool {
	for i := 0; i < len(between); {
		switch between[i] {
		case '\n':     return true
		case '\\':     return false
		case '/', '#': i = end_of_comment(between, i)
		case:          i += 1
		}
	}
	return at_end
}

// Adds the comments between two tokens, and counts the line breaks before `item`, which comes after them.
@(private="file")
collect_comments :: proc(inout f: Formatter, inout item: Item, from, to: int) {
	breaks := 0
	joined := false
	for i := from; i < to; {
		c := f.src[i]
		switch c {
		case '\n': breaks += 1
		case '\\': joined ||= breaks == 0 // else the line had ended already
		case '/', '#':
			end := end_of_comment(f.src, i)
			append(inout f.items, Item{-1, i, end, breaks, joined})
			breaks = 0
			joined = false
			i = end
			continue
		}
		i += 1
	}
	item.breaks = breaks
	item.joined = joined
}

// Without the line break after a comment to the end of the line, and without spaces before it.
@(private="file")
end_of_comment :: proc(src: string, start: int) -> int {
	if strings.has_prefix(src[start:], "/*") {
		depth := 0
		for i := start; i < len(src); i += 1 {
			if strings.has_prefix(src[i:], "/*") {
				depth += 1
				i += 1
			} else if strings.has_prefix(src[i:], "*/") {
				depth -= 1
				i += 1
				if depth == 0 { return i + 1 }
			}
		}
		return len(src)
	}
	is_tag := strings.has_prefix(src[start:], "#+")
	i := start + 1
	for i < len(src) && src[i] != '\n' && !(is_tag && src[i] == '/' && i+1 < len(src) && (src[i+1] == '/' || src[i+1] == '*')) { i += 1 }
	for src[i-1] == ' ' || src[i-1] == '\t' || src[i-1] == '\r' { i -= 1 }
	return i
}

@(private="file")
is_line_comment :: proc(f: Formatter, item: Item) -> bool { return item.token < 0 && !strings.has_prefix(f.src[item.start:], "/*") }

@(private="file")
Bracket :: struct {
	token, indent: int,
	in_case:       bool, // between `case` and its colon
}

@(private="file")
write_lines :: proc(inout f: Formatter) {
	f.cases = make([dynamic]bool, len(f.items))
	for i := len(f.items) - 1; i >= 0; i -= 1 {
		if f.items[i].token >= 0 { f.cases[i] = f.tokens[f.items[i].token].kind == .Case } else if i+1 < len(f.items) { f.cases[i] = f.items[i+1].breaks == 1 && f.cases[i+1] }
	}
	open: [dynamic]Bracket // those that are not closed yet, and how far the statement is indented that they are in
	base := 0          // the same for whatever comes next in this line
	continued := false // whether this line goes on with a statement from the one before
	last := -1         // token
	first := -1        // token of this line
	for i in 0..<len(f.items) {
		item := f.items[i]
		k := f.tokens[item.token].kind if item.token >= 0 else Token_Kind.EOF
		if i == 0 || item.breaks > 0 {
			end_line(inout f)
			after_open := last >= 0 && f.items[i-1].token == last && is_opening(f.tokens[last].kind)
			line := Line{start = len(f.out.buf), comment = -1, joined = item.joined}
			line.indent, continued = indent_at(f, i, last, open[:])
			base = line.indent
			line.blank = i > 0 && item.breaks > 1 && !after_open && !is_closing(k)
			append(inout f.lines, line)
			first = -1
		} else if needs_space(f, i, last) {
			strings.write_byte(inout f.out, ' ')
		}
		at := len(f.lines) - 1
		if item.token >= 0 {
			// Attributes in the same line do not count.
			if f.lines[at].anchor == .None && f.anchors[item.token] != .None && (first < 0 || f.anchors[item.token] == .Constant && f.tokens[first].kind == .At && f.tokens[last].kind != .Semicolon) {
				f.lines[at].anchor = f.anchors[item.token]
				first = item.token
			}
			if first < 0 { first = item.token }
			if f.lines[at].anchor != .None && f.lines[at].column == 0 && f.aligned[first] == item.token { f.lines[at].column = len(f.out.buf) - f.lines[at].start }
			if is_closing(k) && len(open) > 0 {
				if open[len(open)-1].indent < base { base, continued = open[len(open)-1].indent, false }
				pop(inout open)
			}
			if is_opening(k) {
				is_body := k == .Open_Brace && f.roles[item.token] != .Literal
				append(inout open, Bracket{item.token, base-1 if is_body && continued else base, false})
			}
			if len(open) > 0 && (k == .Case || f.roles[item.token] == .Case_Colon) { open[len(open)-1].in_case = k == .Case }
			last = item.token
		} else if is_line_comment(f, item) && len(f.out.buf) > f.lines[at].start {
			f.lines[at].comment = len(f.out.buf) - f.lines[at].start
		}
		text := f.src[item.start:item.end]
		if strings.index_byte(text, '\n') >= 0 { f.lines[at].tall = true }
		strings.write_string(inout f.out, text)
	}
	end_line(inout f)
}

@(private="file")
end_line :: proc(inout f: Formatter) { if len(f.lines) > 0 { f.lines[len(f.lines)-1].end = len(f.out.buf) } }

// How far the line is indented that starts with the item `at`, and whether that is one more because it goes on with a statement.
// `last` is the token before it.
@(private="file")
indent_at :: proc(f: Formatter, at, last: int, open: []Bracket) -> (indent: int, continued: bool) {
	item := f.items[at]
	if len(open) > 0 && f.cases[at] { return open[len(open)-1].indent, false }
	// A brace in a line of its own stands below what it belongs to.
	is_body := item.token >= 0 && f.tokens[item.token].kind == .Open_Brace && f.roles[item.token] != .Literal
	if len(open) == 0 {
		goes := !is_body && goes_on(f, last, -1)
		return 1 if goes else 0, goes
	}
	inner := open[len(open)-1]
	if item.token >= 0 && is_closing(f.tokens[item.token].kind) {
		// As far as the statement in which the last of the brackets was opened that this line starts by closing.
		left := len(open)
		for i := at; i < len(f.items) && left > 0; i += 1 {
			if f.items[i].token < 0 || !is_closing(f.tokens[f.items[i].token].kind) || i > at && f.items[i].breaks > 0 { break }
			left -= 1
		}
		return open[left].indent, false
	}
	goes := !inner.in_case && !is_body && goes_on(f, last, inner.token)
	return inner.indent+1+(1 if goes else 0), goes
}

// Whether what comes after `last` belongs to the same statement or element, in the brackets that `inner` opens.
@(private="file")
goes_on :: proc(f: Formatter, last, inner: int) -> bool {
	if last < 0 || f.tokens[last+1].kind == .Semicolon || inner >= 0 && f.tokens[inner].kind != .Open_Brace { return false }
	#partial switch f.tokens[last].kind {
	case .Semicolon, .Open_Brace: return false
	case .Comma: return inner < 0 || f.roles[inner] == .None
	case .Colon: return f.roles[last] != .Case_Colon
	}
	return true
}

// Whether there is a space before an item that does not start its line.
@(private="file")
needs_space :: proc(f: Formatter, at, last: int) -> bool {
	item := f.items[at]
	if f.items[at-1].token < 0 || item.token < 0 {
		// Around comments, except inside of brackets and before what follows closely.
		if item.token < 0 { return is_line_comment(f, item) || f.items[at-1].token < 0 || !is_opening(f.tokens[last].kind) || f.tokens[last].kind == .Open_Brace && f.roles[last] != .Literal }
		#partial switch f.tokens[item.token].kind {
		case .Comma, .Semicolon, .Close_Paren, .Close_Bracket: return false
		case .Close_Brace: return f.roles[item.token] != .Literal
		}
		return true
	}
	return is_apart(f, last, item.token) || would_merge(token_string(f, last), token_string(f, item.token))
}

@(private="file")
token_string :: proc(f: Formatter, at: int) -> string { return text_of(f.src, f.tokens[at]) }

@(private="file")
is_apart :: proc(f: Formatter, a, b: int) -> bool {
	left, right := f.tokens[a].kind, f.tokens[b].kind
	left_role, right_role := f.roles[a], f.roles[b]
	if left == .Open_Paren || left == .Open_Bracket || right == .Close_Paren || right == .Close_Bracket { return false }
	if left == .Open_Brace { return right != .Close_Brace && left_role != .Literal }
	if right == .Close_Brace { return right_role != .Literal }
	if right == .Comma { return false }
	if right == .Semicolon { return left == .For || left == .If || left == .Switch }
	if left == .Comma || left == .Semicolon { return true }
	if left_role == .Tight || right_role == .Tight || right_role == .Suffix { return false }
	if left_role == .Spaced || right_role == .Spaced && left != .Colon { return true }
	// `x: T`, but `x := y` and `x :: y`.
	if left == .Colon {
		if a > 0 && f.tokens[a-1].kind == .Colon { return true }
		return left_role == .Case_Colon || right != .Colon && right != .Eq
	}
	if right == .Colon {
		next := f.tokens[b+1].kind
		return right_role == .None && (next == .Colon || next == .Eq)
	}
	if left_role == .Prefix || left == .Period { return false }
	operand := ends_operand(f, a)
	#partial switch right {
	case .Period: return !operand
	case .Open_Paren:
		if left == .Proc || left == .Cast || left == .Transmute || left == .Struct || left == .Union { return false }
		if left == .String { return true } // a calling convention
		return !operand || !takes_operand(f, a)
	case .Open_Bracket:
		if left == .Map || left == .Bit_Set || left == .Matrix || left == .Bit_Field { return false }
		return !operand || !takes_operand(f, a)
	case .Open_Brace: return right_role != .Literal || !operand && left != .Proc
	}
	#partial switch left {
	case .Close_Bracket: // the length of an array type, and its elements
		#partial switch right {
		case .Ident, .Proc, .Struct, .Union, .Enum, .Map, .Dollar, .Pointer, .Distinct, .Typeid, .Hash, .Bit_Set, .Matrix: return false
		}
	case .Close_Paren:
		open := f.matching[a]
		if open > 0 && (f.tokens[open-1].kind == .Cast || f.tokens[open-1].kind == .Transmute) { return false }
	}
	return true
}

// Whether `(` or `[` after the name at `at` belongs to it, which it does not after `#type` and its like.
@(private="file")
takes_operand :: proc(f: Formatter, at: int) -> bool {
	if at == 0 || f.tokens[at-1].kind != .Hash { return true }
	switch token_string(f, at) {
	case "type", "partial", "force_inline", "force_no_inline", "must_tail", "no_bounds_check", "bounds_check", "type_assert", "no_type_assert": return false
	}
	return true
}

// Whether the two would be read as something else without a space.
@(private="file")
would_merge :: proc(a, b: string) -> bool {
	if len(a) == 0 || len(b) == 0 { return false }
	x := b[0]
	switch a {
	case "+": return x == '+' || x == '='
	case "-": return x == '-' || x == '=' || x == '>'
	case "&": return x == '&' || x == '~' || x == '='
	case "|": return x == '|' || x == '='
	case "%": return x == '%' || x == '='
	case "<": return x == '<' || x == '='
	case ">": return x == '>' || x == '='
	case "/": return x == '/' || x == '*' || x == '='
	case "=", "!", "*", "~", "<<", ">>", "%%", "&~", "&&", "||": return x == '='
	case ".":  return x == '.' || is_digit(x)
	case "..": return x == '<' || x == '='
	case "--": return x == '-'
	case "#":  return x == '+' || x == '!'
	}
	word :: proc(c: u8) -> bool { return is_letter(c) || is_digit(c) }
	if word(a[len(a)-1]) && word(x) { return true }
	return a[len(a)-1] == '.' && is_digit(a[0]) && x == '.'
}

// ---- Columns.

@(private="file")
width :: proc(s: string) -> int {
	n := 0
	for i in 0..<len(s) { if s[i]&0xc0 != 0x80 { n += 1 } }
	return n
}

// The lines, indented and aligned.
@(private="file")
pad :: proc(f: Formatter) -> String {
	text := strings.to_string(f.out)
	before_anchor := make([dynamic]int, len(f.lines))
	before_comment := make([dynamic]int, len(f.lines))
	widths := make([dynamic]int, len(f.lines))
	for line, i in f.lines { widths[i] = width(text[line.start:][:line.column]) if line.anchor != .None && line.column > 0 && !line.tall else -1 }
	align(f, widths[:], true, inout before_anchor)
	for line, i in f.lines { widths[i] = width(text[line.start:][:line.comment])+before_anchor[i] if line.comment > 0 && !line.tall else -1 }
	align(f, widths[:], false, inout before_comment)

	b := strings.builder_make()
	spaces :: proc(inout b: strings.Builder, c: u8, n: int) { for _ in 0..<n { strings.write_byte(inout b, c) } }
	for line, i in f.lines {
		if line.blank { strings.write_byte(inout b, '\n') }
		spaces(inout b, '\t', line.indent)
		at := line.start
		if before_anchor[i] > 0 {
			strings.write_string(inout b, text[at:line.start+line.column])
			spaces(inout b, ' ', before_anchor[i])
			at = line.start + line.column
		}
		if before_comment[i] > 0 {
			strings.write_string(inout b, text[at:line.start+line.comment])
			spaces(inout b, ' ', before_comment[i])
			at = line.start + line.comment
		}
		strings.write_string(inout b, text[at:line.end])
		if i+1 < len(f.lines) && f.lines[i+1].joined { strings.write_string(inout b, " \\") }
		strings.write_byte(inout b, '\n')
	}
	return strings.finish(sink b)
}

// How many spaces each line needs so that those next to each other reach the same width. Below zero: not this line.
@(private="file")
align :: proc(f: Formatter, widths: []int, by_anchor: bool, inout padding: [dynamic]int) {
	for from := 0; from < len(widths); {
		to := from + 1
		if widths[from] < 0 {
			from = to
			continue
		}
		most := widths[from]
		for to < len(widths) && widths[to] >= 0 && !f.lines[to].blank && f.lines[to].indent == f.lines[from].indent {
			if by_anchor && f.lines[to].anchor != f.lines[from].anchor || abs(widths[to]-widths[to-1]) > MAX_PADDING { break }
			most = max(most, widths[to])
			to += 1
		}
		for i in from..<to { padding[i] = most - widths[i] }
		from = to
	}
}

// ---- Whether it still says the same.

@(private="file")
Comment :: struct { after: int, text: string }

// Every comment, with the number of tokens before it. Semicolons do not count: a line break can stand for one.
@(private="file")
comments_of :: proc(src: string, tokens: []Token) -> [dynamic]Comment {
	out: [dynamic]Comment
	at := 3 if strings.has_prefix(src, "\ufeff") else 0
	count := 0
	for t in tokens {
		if t.kind == .Semicolon { continue }
		for at < t.start {
			if src[at] != '/' && src[at] != '#' {
				at += 1
				continue
			}
			end := end_of_comment(src, at)
			append(inout out, Comment{count, src[at:end]})
			at = end
		}
		at = t.end
		count += 1
	}
	return out
}

@(private="file")
same_program :: proc(a, b: string) -> bool {
	left, right := lex(a), lex(b)
	// The last line may not have ended, because of a `\` after it.
	n, m := len(left.tokens), len(right.tokens)
	if m == n+1 && m > 1 && right.tokens[m-2].newline && !left.tokens[n-1].newline {
		end := right.tokens[m-1]
		pop(inout right.tokens)
		right.tokens[m-2] = end
	}
	if len(right.problems) > 0 || len(left.tokens) != len(right.tokens) { return false }
	for x, i in left.tokens {
		y := right.tokens[i]
		if x.kind != y.kind || x.newline && !y.newline || x.kind != .Semicolon && text_of(a, x) != text_of(b, y) { return false }
	}
	before, after := comments_of(a, left.tokens[:]), comments_of(b, right.tokens[:])
	if len(before) != len(after) { return false }
	for x, i in before { if x.after != after[i].after || x.text != after[i].text { return false } }
	return true
}
