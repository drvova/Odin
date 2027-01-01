// A recursive-descent parser from tokens to a `syntax.Tree`. It follows `core:odin/parser`, except
// that two statements on one line need a `;` between them, as the Odin compiler demands too.
//
// After a syntax error every procedure sees the end of the file, so all of them return without
// another word. The innermost list of statements that finds a place to go on brings the tokens back.
package frontend

import "std:fmt"
import "syntax"

// Deeper source is refused here, so that neither the parser nor a walk over a tree can exhaust the stack
// that `main` reserves for the compiler.
@(private) MAX_NESTING :: 1000

@(private)
Parser :: struct {
	tokens:      [dynamic]Token,
	src:         string,
	at, prev:    int, // tokens
	failed_at:   int, // the token at which a syntax error was found, or -1
	depth:       int,
	expr_level:  int, // below 0 in the head of a statement, where `{` opens its body; above 0, line breaks mean nothing
	allow_range: bool,
	allow_in:    bool, // in a head, where `in` else belongs to the statement
	allow_type:  bool,
	in_proc:     bool,
	tree:        syntax.Tree,
	imports:     [dynamic]Node_Id,
	heights:     [dynamic]u32, // of the nodes
	problems:    [dynamic]Problem,
}

// The name that `t` is, or "".
@(private="file") ident :: proc(src: string, t: Token) -> string { return src[t.start:t.end] if t.kind == .Ident else "" }
@(private="file") kind  :: proc(p: Parser) -> Token_Kind { return p.tokens[p.at].kind }
@(private="file") start :: proc(p: Parser) -> int { return p.tokens[p.at].start }
@(private="file") end   :: proc(p: Parser) -> int { return p.tokens[p.prev].end } // of what was read so far
@(private) text_of      :: proc(src: string, t: Token) -> string { return src[t.start:t.end] }

@(private="file")
advance :: proc(inout p: Parser) {
	p.prev = p.at
	p.at = following(p, p.at)
}

// The token after `at`, as seen from here.
@(private="file")
following :: proc(p: Parser, at: int) -> int {
	next := min(at+1, len(p.tokens)-1)
	for p.expr_level > 0 && p.tokens[next].newline { next = min(next+1, len(p.tokens)-1) }
	return next
}

@(private="file")
peek :: proc(p: Parser, ahead := 1) -> Token {
	at := p.at
	for _ in 0..<ahead { at = following(p, at) }
	return p.tokens[at]
}

@(private="file")
allow :: proc(inout p: Parser, k: Token_Kind) -> bool {
	if kind(p) != k { return false }
	advance(inout p)
	return true
}

@(private="file")
expect :: proc(inout p: Parser, k: Token_Kind) -> bool {
	if allow(inout p, k) { return true }
	fail(inout p, fmt.aprintf("expected '%s', got '%s'", token_text(k), current_text(p)))
	return false
}

@(private="file")
fail :: proc(inout p: Parser, sink message: String) { fail_at(inout p, start(p), sink message) }

// Gives up on the statement.
@(private="file")
fail_at :: proc(inout p: Parser, at: int, sink message: String, k := Problem_Kind.Syntax) {
	if p.failed_at >= 0 { return }
	append(inout p.problems, Problem{k, at, at+1, message})
	p.failed_at = p.at
	p.at = len(p.tokens) - 1
}

@(private="file")
failed :: proc(p: Parser) -> bool { return p.failed_at >= 0 }

// Notes a mistake that does not keep us from reading on.
@(private="file")
complain :: proc(inout p: Parser, at: int, sink message: String) {
	if !failed(p) { append(inout p.problems, Problem{.Syntax, at, at+1, message}) }
}

// Something that Safe Odin has no meaning for, at a node that stands for something else.
@(private="file")
refuse :: proc(inout p: Parser, n: Node_Id, what: string) {
	if failed(p) { return }
	node := p.tree.nodes[n]
	append(inout p.problems, Problem{.Unsupported, node.start, node.end, String(what)})
}

// Goes on after a failed statement that started at the token `from`: at the brace that closes its
// block, or at the next line that is not indented deeper. Fails if that line belongs to an outer block.
@(private="file")
resume :: proc(inout p: Parser, from: int) -> bool {
	if !failed(p) { return true }
	if p.failed_at >= len(p.tokens)-1 { return false }
	column := p.tokens[from].column
	depth := 0
	for i := max(p.failed_at, from); i < len(p.tokens); i += 1 {
		t := p.tokens[i]
		fresh := i > from && t.line > p.tokens[i-1].line && !t.newline
		if t.kind == .EOF || fresh && t.column <= column && t.kind != .Close_Brace || t.kind == .Close_Brace && depth == 0 {
			p.at = i
			p.prev = max(i-1, 0)
			if t.kind != .EOF && t.column < column && t.kind != .Close_Brace {
				p.failed_at = i
				p.at = len(p.tokens) - 1
				return false
			}
			p.failed_at = -1
			return true
		}
		#partial switch t.kind {
		case .Open_Brace:  depth += 1
		case .Close_Brace: depth -= 1
		}
	}
	return false
}

// Whether something other than the end of a list starts here, no deeper than `column`.
@(private="file")
starts_line_at :: proc(p: Parser, column: int) -> bool {
	t := p.tokens[p.at]
	#partial switch t.kind {
	case .Semicolon, .Close_Brace, .Close_Bracket, .Close_Paren: return false
	}
	return t.column <= column && t.line > p.tokens[p.prev].line
}

@(private="file")
add :: proc(inout p: Parser, from, to: int, data: Data) -> Node_Id {
	id := Node_Id(len(p.tree.nodes))
	size := len(p.src)
	first := clamp(from, 0, size)
	last := clamp(to, first, size)
	if first == last { last = min(first+1, size) }
	height := height_of(p, data) + 1
	if height > MAX_NESTING { too_deep(inout p, first) }
	append(inout p.tree.nodes, syntax.Node{first, last, data})
	append(inout p.heights, height)
	return id
}

@(private="file")
too_deep :: proc(inout p: Parser, at: int) {
	fail_at(inout p, at, fmt.aprintf("code nested more than %d levels deep", MAX_NESTING), .Unreadable)
	p.failed_at = len(p.tokens) - 1 // nothing after it either
}

@(private="file")
list_of :: proc(inout p: Parser, ids: []Node_Id) -> List {
	first := len(p.tree.links)
	for id in ids { append(inout p.tree.links, id) }
	return List{u32(first), u32(len(ids))}
}

@(private="file")
only :: proc(inout p: Parser, id: Node_Id) -> List { return list_of(inout p, {id}) }

@(private="file")
height_of :: proc(p: Parser, d: Data) -> u32 {
	list :: proc(p: Parser, l: List) -> u32 {
		most := u32(0)
		for i in 0..<l.count { most = max(most, p.heights[p.tree.links[l.first+i]]) }
		return most
	}
	h := p.heights[:]
	switch x in d {
	case syntax.Unsupported, syntax.Unsupported_Type, syntax.Bad_Expr, syntax.Ident, syntax.Undef, syntax.Basic_Lit, syntax.Load_Expr,
		syntax.Typeid_Type, syntax.Empty_Stmt, syntax.Branch_Stmt, syntax.Import_Decl: return 0
	case syntax.Proc_Lit:               return max(h[x.type], h[x.body])
	case syntax.Comp_Lit:               return max(h[x.type], list(p, x.elems))
	case syntax.Unary_Expr:             return h[x.expr]
	case syntax.Binary_Expr:            return max(h[x.left], h[x.right])
	case syntax.Paren_Expr:             return h[x.expr]
	case syntax.Selector_Expr:          return max(h[x.expr], h[x.field])
	case syntax.Implicit_Selector_Expr: return h[x.field]
	case syntax.Index_Expr:             return max(h[x.expr], h[x.index])
	case syntax.Deref_Expr:             return h[x.expr]
	case syntax.Slice_Expr:             return max(h[x.expr], max(h[x.low], h[x.high]))
	case syntax.Call_Expr:              return max(h[x.expr], list(p, x.args))
	case syntax.Field_Value:            return max(h[x.field], h[x.value])
	case syntax.Ternary_If_Expr:        return max(h[x.x], max(h[x.cond], h[x.y]))
	case syntax.Ternary_When_Expr:      return max(h[x.x], max(h[x.cond], h[x.y]))
	case syntax.Or_Else_Expr:           return max(h[x.x], h[x.y])
	case syntax.Or_Return_Expr:         return h[x.expr]
	case syntax.Type_Assertion:         return max(h[x.expr], h[x.type])
	case syntax.Type_Cast:              return max(h[x.type], h[x.expr])
	case syntax.Distinct_Type:          return h[x.type]
	case syntax.Helper_Type:            return h[x.type]
	case syntax.Poly_Type:              return h[x.specialization]
	case syntax.Proc_Type:              return max(list(p, x.params), list(p, x.results))
	case syntax.Pointer_Type:           return h[x.elem]
	case syntax.Multi_Pointer_Type:     return h[x.elem]
	case syntax.Array_Type:             return max(h[x.len], h[x.elem])
	case syntax.Dynamic_Array_Type:     return h[x.elem]
	case syntax.Map_Type:               return max(h[x.key], h[x.value])
	case syntax.Struct_Type:            return max(list(p, x.poly_params), list(p, x.fields))
	case syntax.Union_Type:             return list(p, x.variants)
	case syntax.Enum_Type:              return max(h[x.base_type], list(p, x.fields))
	case syntax.Field:                  return max(list(p, x.names), max(h[x.type], h[x.default_value]))
	case syntax.Expr_Stmt:              return h[x.expr]
	case syntax.Assign_Stmt:            return max(list(p, x.lhs), list(p, x.rhs))
	case syntax.Block_Stmt:             return list(p, x.stmts)
	case syntax.If_Stmt:                return max(max(h[x.init], h[x.cond]), max(h[x.body], h[x.else_stmt]))
	case syntax.When_Stmt:              return max(h[x.cond], max(h[x.body], h[x.else_stmt]))
	case syntax.Return_Stmt:            return list(p, x.results)
	case syntax.Defer_Stmt:             return h[x.stmt]
	case syntax.For_Stmt:               return max(max(h[x.init], h[x.cond]), max(h[x.post], h[x.body]))
	case syntax.Range_Stmt:             return max(max(h[x.init], list(p, x.vals)), max(h[x.expr], h[x.body]))
	case syntax.Case_Clause:            return max(list(p, x.list), list(p, x.body))
	case syntax.Switch_Stmt:            return max(h[x.init], max(h[x.cond], h[x.body]))
	case syntax.Type_Switch_Stmt:       return max(h[x.tag], h[x.body])
	case syntax.Value_Decl:             return max(max(list(p, x.attributes), list(p, x.names)), max(h[x.type], list(p, x.values)))
	case syntax.Foreign_Block_Decl:     return max(list(p, x.attributes), h[x.body])
	case syntax.Foreign_Import_Decl:    return list(p, x.paths)
	}
	return 0
}

// The statements of a file.
@(private)
parse_tokens :: proc(sink tokens: [dynamic]Token, src: string) -> Parser {
	p := Parser{tokens = tokens, src = src, failed_at = -1, tree = syntax.make_tree()}
	append(inout p.heights, 0)
	for kind(p) == .Semicolon { advance(inout p) }
	if kind(p) == .EOF { return p }
	if kind(p) != .Package {
		fail(inout p, "Expected a package declaration at the start of the file")
		return p
	}
	advance(inout p)
	if ident(p.src, p.tokens[p.at]) == "_" { complain(inout p, start(p), "invalid package name '_'") }
	expect(inout p, .Ident)
	expect_semicolon(inout p, true)
	resume(inout p, 0)

	decls: [dynamic]Node_Id
	for kind(p) != .EOF {
		from := p.at
		if n := parse_stmt(inout p); n != 0 {
			check_file_scope(inout p, n, false)
			append(inout decls, n)
		}
		if failed(p) {
			resume(inout p, from)
			for kind(p) != .EOF && !starts_line_at(p, p.tokens[from].column) { advance(inout p) }
		}
	}
	p.tree.decls = list_of(inout p, decls[:])
	imports := clone(p.imports)
	p.tree.imports = list_of(inout p, imports[:])
	return p
}

@(private="file")
check_file_scope :: proc(inout p: Parser, n: Node_Id, in_when: bool) {
	node := p.tree.nodes[n]
	#partial switch x in node.data {
	case syntax.Value_Decl, syntax.Foreign_Import_Decl, syntax.Foreign_Block_Decl, syntax.Unsupported: return
	case syntax.Import_Decl:
		if in_when { complain(inout p, node.start, "cannot use 'import' within a 'when' statement. Prefer using the file suffixes (e.g. foo_windows.odin) or '#+build' tags") }
		return
	case syntax.When_Stmt:
		check_file_scope(inout p, x.body, true)
		if x.else_stmt != 0 { check_file_scope(inout p, x.else_stmt, true) }
		return
	case syntax.Block_Stmt:
		if in_when {
			for i in 0..<x.stmts.count { check_file_scope(inout p, p.tree.links[x.stmts.first+i], true) }
			return
		}
	case syntax.Expr_Stmt:
		if call, is_call := p.tree.nodes[x.expr].data.(syntax.Call_Expr); is_call {
			if _, is_directive := p.tree.nodes[call.expr].data.(syntax.Unsupported); is_directive { return }
		}
		if _, is_load := p.tree.nodes[x.expr].data.(syntax.Load_Expr); is_load { return }
		if _, is_directive := p.tree.nodes[x.expr].data.(syntax.Unsupported); is_directive { return }
		complain(inout p, node.start, "only declarations are allowed at file scope, got an expression statement")
		return
	}
	complain(inout p, node.start, "only declarations are allowed at file scope")
}

// ---- Statements.

// The end of a statement: a `;`, a line break, or what closes the block around it. After a body it is optional.
@(private="file")
expect_semicolon :: proc(inout p: Parser, optional: bool) {
	if allow(inout p, .Semicolon) || p.tokens[p.prev].kind == .Semicolon { return }
	t := p.tokens[p.at]
	#partial switch t.kind {
	case .EOF, .Close_Brace, .Close_Paren, .Else: return
	}
	if !optional && t.line <= p.tokens[p.prev].line { fail(inout p, fmt.aprintf("expected ';', got '%s'", current_text(p))) }
}

// Whether a statement ends in a body, after which nothing has to follow.
@(private="file")
ends_in_body :: proc(p: Parser, n: Node_Id) -> bool {
	#partial switch x in p.tree.nodes[n].data {
	case syntax.Proc_Lit, syntax.Empty_Stmt, syntax.Block_Stmt, syntax.If_Stmt, syntax.When_Stmt, syntax.For_Stmt, syntax.Range_Stmt,
		syntax.Switch_Stmt, syntax.Type_Switch_Stmt, syntax.Import_Decl, syntax.Foreign_Import_Decl, syntax.Foreign_Block_Decl: return true
	case syntax.Struct_Type, syntax.Union_Type, syntax.Enum_Type: return !p.in_proc
	case syntax.Distinct_Type: return ends_in_body(p, x.type)
	case syntax.Helper_Type:   return ends_in_body(p, x.type)
	case syntax.Pointer_Type:  return ends_in_body(p, x.elem)
	case syntax.Value_Decl:    return !x.is_mutable && x.values.count > 0 && ends_in_body(p, p.tree.links[x.values.first+x.values.count-1])
	}
	return false
}

// The `{`, `else` or `where` of the statement before it may stand in the next line.
@(private="file")
skip_newline_before :: proc(inout p: Parser, a: Token_Kind, b := Token_Kind.Where) {
	if !p.tokens[p.at].newline { return }
	next := peek(p)
	if (next.kind == a || next.kind == b) && next.line <= p.tokens[p.at].line+1 { advance(inout p) }
}

@(private="file")
skip_newline :: proc(inout p: Parser) { if p.tokens[p.at].newline { advance(inout p) } }

// Up to a `}`, a `case` or the end of the file.
@(private="file")
parse_stmts :: proc(inout p: Parser) -> List {
	list: [dynamic]Node_Id
	for kind(p) != .Close_Brace && kind(p) != .Case && kind(p) != .EOF {
		from := p.at
		n := parse_stmt(inout p)
		if n != 0 { append(inout list, n) }
		if !resume(inout p, from) { break }
	}
	return list_of(inout p, list[:])
}

// `{ ... }`
@(private="file")
parse_body :: proc(inout p: Parser) -> Node_Id {
	skip_newline_before(inout p, .Open_Brace)
	level := p.expr_level
	p.expr_level = 0
	open := start(p)
	stmts: List
	if expect(inout p, .Open_Brace) { stmts = parse_stmts(inout p) }
	p.expr_level = level
	close := start(p)
	expect(inout p, .Close_Brace)
	return add(inout p, open, end(p), syntax.Block_Stmt{open = open, close = close, stmts = stmts})
}

// The body of a statement: a block, or `do` and one statement in the same line.
@(private="file")
parse_do_or_body :: proc(inout p: Parser, line: int) -> Node_Id {
	if !allow(inout p, .Do) { return parse_body(inout p) }
	if p.tokens[p.at].line != line { complain(inout p, start(p), "the body of a 'do' must be on the same line as its statement") }
	at := start(p)
	n := parse_stmt(inout p)
	if n == 0 {
		complain(inout p, at, "expected a non-empty statement")
		return 0
	}
	node := p.tree.nodes[n]
	if _, is_block := node.data.(syntax.Block_Stmt); is_block {
		complain(inout p, node.start, "expected a normal statement rather than a block statement")
		return n
	}
	stmts := only(inout p, n)
	return add(inout p, node.start, node.end, syntax.Block_Stmt{open = node.start, close = node.end, stmts = stmts, uses_do = true})
}

@(private="file")
parse_stmt :: proc(inout p: Parser) -> Node_Id {
	if p.depth >= MAX_NESTING {
		too_deep(inout p, start(p))
		return 0
	}
	p.depth += 1
	n := parse_any_stmt(inout p)
	p.depth -= 1
	return n
}

@(private="file")
parse_any_stmt :: proc(inout p: Parser) -> Node_Id {
	from := start(p)
	line := p.tokens[p.at].line
	#partial switch k := kind(p); k {
	case .Semicolon:
		advance(inout p)
		return 0
	case .Context, .Proc, .Ident, .Integer, .Float, .Imag, .Rune, .String, .Open_Paren, .Pointer, .Add, .Sub, .Xor, .Not, .And, .Asm, .Open_Bracket:
		n := parse_simple_stmt(inout p, false, true)
		expect_semicolon(inout p, ends_in_body(p, n))
		if e, is_expr := p.tree.nodes[n].data.(syntax.Expr_Stmt); is_expr && p.in_proc {
			if _, unused := p.tree.nodes[e.expr].data.(syntax.Proc_Lit); unused { complain(inout p, from, "procedure literal evaluated but not used") }
		}
		return n
	case .Foreign:    return parse_foreign(inout p, List{})
	case .Import:     return parse_import(inout p)
	case .If:         return parse_if(inout p)
	case .When:       return parse_when(inout p)
	case .For:        return parse_for(inout p)
	case .Switch:     return parse_switch(inout p)
	case .Open_Brace: return parse_body(inout p)
	case .Defer:
		advance(inout p)
		at := start(p)
		n := parse_stmt(inout p)
		if n == 0 {
			complain(inout p, at, "empty statement after defer (e.g. ';')")
			return 0
		}
		#partial switch _ in p.tree.nodes[n].data {
		case syntax.Defer_Stmt:  complain(inout p, at, "you cannot defer a defer statement")
		case syntax.Return_Stmt: complain(inout p, at, "you cannot defer a return statement")
		}
		return add(inout p, from, p.tree.nodes[n].end, syntax.Defer_Stmt{n})
	case .Return:
		advance(inout p)
		results: [dynamic]Node_Id
		for kind(p) != .Semicolon && kind(p) != .Close_Brace && kind(p) != .EOF {
			append(inout results, parse_expr(inout p, false))
			if !allow(inout p, .Comma) { break }
		}
		to := end(p)
		expect_semicolon(inout p, false)
		return add(inout p, from, to, syntax.Return_Stmt{list_of(inout p, results[:])})
	case .Break, .Continue, .Fallthrough:
		advance(inout p)
		label: Node_Id
		if k != .Fallthrough && kind(p) == .Ident { label = parse_ident(inout p) }
		to := end(p)
		expect_semicolon(inout p, false)
		if k == .Fallthrough { return add(inout p, from, to, syntax.Unsupported{"`fallthrough`"}) }
		return add(inout p, from, to, syntax.Branch_Stmt{label, k == .Break})
	case .Using:
		advance(inout p)
		if kind(p) == .Import {
			fail(inout p, "'using import' is not allowed, please use the import name explicitly")
			return 0
		}
		names := parse_exprs(inout p, true)
		if allow(inout p, .Colon) {
			n := parse_value_decl(inout p, List{}, names[:])
			refuse(inout p, n, "`using`")
			return n
		}
		to := end(p)
		expect_semicolon(inout p, false)
		return add(inout p, from, to, syntax.Unsupported{"`using`"})
	case .At:   return parse_attributed(inout p)
	case .Hash: return parse_directive_stmt(inout p, from, line)
	case .Else:
		fail(inout p, "'else' unattached to an 'if' statement")
		return 0
	}
	fail(inout p, fmt.aprintf("expected a statement, got '%s'", current_text(p)))
	return 0
}

// A directive in front of a statement.
@(private="file")
parse_directive_stmt :: proc(inout p: Parser, from, line: int) -> Node_Id {
	advance(inout p)
	name := ident(p.src, p.tokens[p.at])
	at := start(p)
	switch name {
	case "bounds_check", "no_bounds_check", "type_assert", "no_type_assert":
		// Checks stay on.
		advance(inout p)
		return parse_stmt(inout p)
	case "partial":
		advance(inout p)
		n := parse_stmt(inout p)
		if !failed(p) && !make_partial(inout p, n) { complain(inout p, at, "#partial can only be applied to a switch statement") }
		return n
	case "reverse":
		advance(inout p)
		n := parse_stmt(inout p)
		if failed(p) { return n }
		if _, is_range := p.tree.nodes[n].data.(syntax.Range_Stmt); is_range {
			refuse(inout p, n, "`#unroll` and `#reverse`")
		} else {
			complain(inout p, at, "#reverse can only be applied to a 'for in' statement")
		}
		return n
	case "unroll":
		advance(inout p)
		if kind(p) == .Open_Paren { parse_call(inout p, 0, from) }
		n: Node_Id
		if kind(p) == .For { n = parse_stmt(inout p) } else { expect(inout p, .For) }
		refuse(inout p, n, "`#unroll`")
		return n
	case "assert", "panic", "force_inline", "force_no_inline", "must_tail":
		p.at = p.prev // `#`
		n := parse_expr(inout p, true)
		to := end(p)
		expect_semicolon(inout p, false)
		return add(inout p, from, to, syntax.Expr_Stmt{n})
	}
	if name == "" { expect(inout p, .Ident) } else { fail(inout p, fmt.aprintf("unknown tag directive used: '%s'", name)) }
	return 0
}

@(private="file")
make_partial :: proc(inout p: Parser, n: Node_Id) -> bool {
	#partial switch x in p.tree.nodes[n].data {
	case syntax.Switch_Stmt:
		y := x
		y.partial = true
		p.tree.nodes[n].data = y
		return true
	case syntax.Type_Switch_Stmt:
		y := x
		y.partial = true
		p.tree.nodes[n].data = y
		return true
	}
	return false
}

// Expressions, an assignment, or a declaration. `x in y` is an assignment here if `for_head`.
@(private="file")
parse_simple_stmt :: proc(inout p: Parser, for_head: bool, may_label := false) -> Node_Id {
	from := start(p)
	lhs := parse_exprs(inout p, true)
	if failed(p) { return 0 }
	from = p.tree.nodes[lhs[0]].start
	k := kind(p)
	#partial switch k {
	case .Eq, .Add_Eq, .Sub_Eq, .Mul_Eq, .Quo_Eq, .Mod_Eq, .Mod_Mod_Eq, .And_Eq, .Or_Eq, .Xor_Eq, .And_Not_Eq, .Shl_Eq, .Shr_Eq, .Cmp_And_Eq, .Cmp_Or_Eq:
		advance(inout p)
		rhs := parse_exprs(inout p, false)
		if failed(p) { return 0 }
		left := list_of(inout p, lhs[:])
		right := list_of(inout p, rhs[:])
		return add(inout p, from, p.tree.nodes[rhs[len(rhs)-1]].end, syntax.Assign_Stmt{op_of(k), left, right})
	case .In:
		if for_head {
			advance(inout p)
			ranges := p.allow_range
			p.allow_range = true
			x := parse_expr(inout p, false)
			p.allow_range = ranges
			left := list_of(inout p, lhs[:])
			right := only(inout p, x)
			return add(inout p, from, p.tree.nodes[x].end, syntax.Assign_Stmt{.In, left, right})
		}
	case .Colon:
		advance(inout p)
		if may_label && len(lhs) == 1 && begins_labelled(p) {
			require_name(inout p, lhs[0], "a label")
			n := parse_stmt(inout p)
			if !failed(p) { set_label(inout p, n, lhs[0]) }
			return n
		}
		return parse_value_decl(inout p, List{}, lhs[:])
	case .Increment, .Decrement:
		fail(inout p, fmt.aprintf("postfix '%s' statement is not supported", current_text(p)))
		return 0
	}
	if len(lhs) > 1 {
		fail(inout p, fmt.aprintf("expected 1 expression, got %d", len(lhs)))
		return 0
	}
	return add(inout p, from, p.tree.nodes[lhs[0]].end, syntax.Expr_Stmt{lhs[0]})
}

@(private="file")
begins_labelled :: proc(p: Parser) -> bool {
	#partial switch kind(p) {
	case .Open_Brace, .If, .For, .Switch: return true
	case .Hash:
		t := peek(p)
		if t.kind != .Ident { return false }
		switch text_of(p.src, t) {
		case "partial": return peek(p, 2).kind == .Switch
		case "reverse": return peek(p, 2).kind == .For
		case "unroll":  return true
		}
	}
	return false
}

@(private="file")
set_label :: proc(inout p: Parser, n, label: Node_Id) {
	data := p.tree.nodes[n].data
	#partial switch x in data {
	case syntax.Block_Stmt:
		y := x
		y.label = label
		data = y
	case syntax.If_Stmt:
		y := x
		y.label = label
		data = y
	case syntax.For_Stmt:
		y := x
		y.label = label
		data = y
	case syntax.Range_Stmt:
		y := x
		y.label = label
		data = y
	case syntax.Switch_Stmt:
		y := x
		y.label = label
		data = y
	case syntax.Type_Switch_Stmt:
		y := x
		y.label = label
		data = y
	}
	p.tree.nodes[n].data = data
}

// Whatever a declaration or a label gives a name to, that name is a single word.
@(private="file")
require_name :: proc(inout p: Parser, n: Node_Id, of: string) {
	if failed(p) { return }
	node := p.tree.nodes[n]
	found: string
	#partial switch x in node.data {
	case syntax.Ident:         return
	case syntax.Call_Expr:     found = "a call"
	case syntax.Selector_Expr: found = "a selector"
	case syntax.Index_Expr, syntax.Slice_Expr: found = "an index expression"
	case syntax.Paren_Expr: found = "an expression in parentheses"
	case syntax.Unary_Expr, syntax.Binary_Expr: found = "an operation"
	case syntax.Basic_Lit: found = "a literal"
	case: found = "something else"
	}
	append(inout p.problems, Problem{.Syntax, node.start, node.end, fmt.aprintf("the name of %s must be an identifier, got %s", of, found)})
}

// The rest of `names: type = values`, after the first colon.
@(private="file")
parse_value_decl :: proc(inout p: Parser, attributes: List, names: []Node_Id) -> Node_Id {
	if failed(p) || len(names) == 0 { return 0 }
	for n in names { require_name(inout p, n, "a declaration") }
	from := p.tree.nodes[names[0]].start
	type := parse_optional_type(inout p)
	is_mutable := true
	values: [dynamic]Node_Id
	if kind(p) == .Eq || kind(p) == .Colon {
		is_mutable = kind(p) == .Eq
		advance(inout p)
		values = parse_exprs(inout p, false)
		if len(values) > len(names) {
			complain(inout p, start(p), "too many values on the right-hand side of the declaration")
		} else if len(values) < len(names) && !is_mutable {
			complain(inout p, start(p), "all constant declarations must be defined")
		} else if len(values) != len(names) && !p.in_proc {
			complain(inout p, p.tree.nodes[values[0]].start, fmt.aprintf("expected %d expressions on the right-hand side, got %d", len(names), len(values)))
		}
	} else if type == 0 {
		fail(inout p, "missing variable type or initialization")
	}
	if failed(p) { return 0 }
	to := end(p)
	if p.expr_level >= 0 { expect_semicolon(inout p, !is_mutable && ends_in_body(p, values[len(values)-1])) }
	name_list := list_of(inout p, names)
	value_list := list_of(inout p, values[:])
	return add(inout p, from, to, syntax.Value_Decl{attributes, name_list, type, value_list, is_mutable})
}

// `@(...)`, or several, and the declaration they belong to.
@(private="file")
parse_attributed :: proc(inout p: Parser) -> Node_Id {
	elems: [dynamic]Node_Id
	for allow(inout p, .At) {
		if kind(p) == .Ident {
			append(inout elems, parse_ident(inout p))
		} else if expect(inout p, .Open_Paren) {
			p.expr_level += 1
			for kind(p) != .Close_Paren && kind(p) != .EOF {
				name := parse_ident(inout p)
				if allow(inout p, .Eq) {
					value := parse_value(inout p)
					name = add(inout p, p.tree.nodes[name].start, p.tree.nodes[value].end, syntax.Field_Value{name, value})
				}
				append(inout elems, name)
				if !allow(inout p, .Comma) { break }
			}
			p.expr_level -= 1
			expect(inout p, .Close_Paren)
		}
		skip_newline(inout p)
	}
	at := start(p)
	if kind(p) == .Foreign {
		attributes := list_of(inout p, elems[:])
		return parse_foreign(inout p, attributes)
	}
	n := parse_stmt(inout p)
	if failed(p) { return 0 }
	attributes := list_of(inout p, elems[:])
	#partial switch x in p.tree.nodes[n].data {
	case syntax.Value_Decl:
		y := x
		y.attributes = attributes
		p.tree.nodes[n].data = y
	case syntax.Import_Decl: refuse(inout p, n, "attributes on imports")
	case: complain(inout p, at, "expected a value or foreign declaration after an attribute")
	}
	return n
}

@(private="file")
parse_import :: proc(inout p: Parser) -> Node_Id {
	from := start(p)
	advance(inout p)
	name := ident(p.src, p.tokens[p.at])
	if name != "" { advance(inout p) }
	path := p.tokens[p.at]
	if !expect(inout p, .String) { return 0 }
	if p.in_proc { complain(inout p, from, "import declarations cannot be used within a procedure, it must be done at the file scope") }
	expect_semicolon(inout p, true)
	n := add(inout p, from, path.end, syntax.Import_Decl{name, text_of(p.src, path), path.start})
	append(inout p.imports, n)
	return n
}

@(private="file")
parse_foreign :: proc(inout p: Parser, attributes: List) -> Node_Id {
	from := start(p)
	advance(inout p)
	if allow(inout p, .Import) {
		name: Node_Id
		if ident(p.src, p.tokens[p.at]) == "_" { complain(inout p, start(p), "illegal foreign import name: '_'") }
		if kind(p) == .Ident { name = parse_ident(inout p) }
		paths: [dynamic]Node_Id
		if allow(inout p, .Open_Brace) {
			for kind(p) != .Close_Brace && kind(p) != .EOF {
				append(inout paths, parse_expr(inout p, false))
				if !allow(inout p, .Comma) { break }
			}
			skip_newline(inout p)
			expect(inout p, .Close_Brace)
			if len(paths) == 0 { complain(inout p, from, "foreign import without any paths") }
		} else {
			t := p.tokens[p.at]
			if expect(inout p, .String) { append(inout paths, add(inout p, t.start, t.end, syntax.Basic_Lit{.String, text_of(p.src, t)})) }
		}
		to := end(p)
		expect_semicolon(inout p, true)
		list := list_of(inout p, paths[:])
		n := add(inout p, from, to, syntax.Foreign_Import_Decl{name, list})
		if attributes.count > 0 { refuse(inout p, n, "attributes on imports") }
		return n
	}
	library: Node_Id
	if kind(p) == .Open_Brace {
		library = add(inout p, from, end(p), syntax.Ident{"_"})
	} else if kind(p) == .Ident {
		library = parse_ident(inout p)
	} else {
		fail_at(inout p, from, "invalid foreign declaration")
		return 0
	}
	skip_newline_before(inout p, .Open_Brace)
	open := start(p)
	decls: [dynamic]Node_Id
	if expect(inout p, .Open_Brace) {
		for kind(p) != .Close_Brace && kind(p) != .EOF {
			at := p.at
			n := parse_stmt(inout p)
			if n != 0 {
				#partial switch _ in p.tree.nodes[n].data {
				case syntax.When_Stmt, syntax.Value_Decl: append(inout decls, n)
				case: complain(inout p, p.tree.nodes[n].start, "foreign blocks only allow procedure and variable declarations")
				}
			}
			if !resume(inout p, at) { break }
		}
	}
	close := start(p)
	expect(inout p, .Close_Brace)
	stmts := list_of(inout p, decls[:])
	body := add(inout p, open, end(p), syntax.Block_Stmt{open = open, close = close, stmts = stmts})
	return add(inout p, from, end(p), syntax.Foreign_Block_Decl{attributes, library, body})
}

// The first part of the head of a statement: `init; cond`, or only `cond`.
@(private="file")
parse_head_stmt :: proc(inout p: Parser, for_head := false) -> Node_Id {
	return 0 if kind(p) == .Semicolon else parse_simple_stmt(inout p, for_head)
}

@(private="file")
is_separator :: proc(p: Parser) -> bool { return kind(p) == .Semicolon && !p.tokens[p.at].newline }

@(private="file")
to_condition :: proc(inout p: Parser, n: Node_Id, what: string) -> Node_Id {
	if n == 0 || failed(p) { return 0 }
	node := p.tree.nodes[n]
	if x, is_expr := node.data.(syntax.Expr_Stmt); is_expr { return x.expr }
	fail_at(inout p, node.start, fmt.aprintf("expected %s, found a simple statement", what))
	return 0
}

@(private="file")
parse_if :: proc(inout p: Parser) -> Node_Id {
	from, line := start(p), p.tokens[p.at].line
	advance(inout p)
	level, ins := p.expr_level, p.allow_in
	p.expr_level = -1
	p.allow_in = true
	init := parse_head_stmt(inout p)
	cond: Node_Id
	if is_separator(p) {
		advance(inout p)
		cond = parse_expr(inout p, false)
	} else {
		cond = to_condition(inout p, init, "boolean expression")
		init = 0
		if cond == 0 { fail(inout p, "expected a condition for if statement") }
	}
	p.expr_level = level
	p.allow_in = ins
	body := parse_do_or_body(inout p, line)
	to := p.tree.nodes[body].end
	other: Node_Id
	skip_newline_before(inout p, .Else)
	if kind(p) == .Else {
		else_line := p.tokens[p.at].line
		advance(inout p)
		#partial switch kind(p) {
		case .If: other = parse_nested(inout p, .If)
		case .Open_Brace, .Do: other = parse_do_or_body(inout p, else_line)
		case: fail(inout p, "expected if statement block statement")
		}
		to = p.tree.nodes[other].end
	}
	return add(inout p, from, to, syntax.If_Stmt{init = init, cond = cond, body = body, else_stmt = other})
}

// The next link of an `else if` chain, which nests in the tree.
@(private="file")
parse_nested :: proc(inout p: Parser, k: Token_Kind) -> Node_Id {
	if p.depth >= MAX_NESTING {
		too_deep(inout p, start(p))
		return 0
	}
	p.depth += 1
	n := parse_if(inout p) if k == .If else parse_when(inout p)
	p.depth -= 1
	return n
}

@(private="file")
parse_when :: proc(inout p: Parser) -> Node_Id {
	from, line := start(p), p.tokens[p.at].line
	advance(inout p)
	level, ins := p.expr_level, p.allow_in
	p.expr_level = -1
	p.allow_in = true
	cond := parse_expr(inout p, false)
	p.expr_level = level
	p.allow_in = ins
	body := parse_do_or_body(inout p, line)
	to := p.tree.nodes[body].end
	other: Node_Id
	skip_newline_before(inout p, .Else)
	if kind(p) == .Else {
		else_line := p.tokens[p.at].line
		advance(inout p)
		#partial switch kind(p) {
		case .When:            other = parse_nested(inout p, .When)
		case .Open_Brace, .Do: other = parse_do_or_body(inout p, else_line)
		case: fail(inout p, "expected when statement block statement")
		}
		to = p.tree.nodes[other].end
	}
	return add(inout p, from, to, syntax.When_Stmt{cond, body, other})
}

@(private="file")
parse_for :: proc(inout p: Parser) -> Node_Id {
	from, line := start(p), p.tokens[p.at].line
	advance(inout p)
	level := p.expr_level
	p.expr_level = -1
	init, cond, post, over: Node_Id
	vals: List
	is_range := false
	#partial switch kind(p) {
	case .Open_Brace, .Do:
	case .In:
		advance(inout p)
		is_range = true
		ranges := p.allow_range
		p.allow_range = true
		over = parse_expr(inout p, false)
		p.allow_range = ranges
	case:
		cond = parse_head_stmt(inout p, true)
		if is_separator(p) && !is_in(p, cond) {
			advance(inout p)
			init, cond = cond, 0
			if kind(p) == .Open_Brace || kind(p) == .Do {
				fail(inout p, fmt.aprintf("Expected ';', followed by a condition expression and post statement, got '%s'", current_text(p)))
			}
			cond = parse_head_stmt(inout p, true)
			if !is_in(p, cond) {
				if !is_separator(p) { fail(inout p, fmt.aprintf("Expected ';', got '%s'", current_text(p))) }
				advance(inout p)
				if kind(p) != .Open_Brace && kind(p) != .Do { post = parse_simple_stmt(inout p, false) }
			}
		}
		if is_in(p, cond) {
			is_range = true
			head, _ := p.tree.nodes[cond].data.(syntax.Assign_Stmt)
			vals = head.lhs
			over = p.tree.links[head.rhs.first]
		}
	}
	p.expr_level = level
	if !is_range { cond = to_condition(inout p, cond, "boolean expression") }
	if !p.tokens[p.at].newline { allow(inout p, .Semicolon) }
	body := parse_do_or_body(inout p, line)
	to := p.tree.nodes[body].end
	if is_range { return add(inout p, from, to, syntax.Range_Stmt{init = init, vals = vals, expr = over, body = body}) }
	return add(inout p, from, to, syntax.For_Stmt{init = init, cond = cond, post = post, body = body})
}

// `x in y`, as `parse_simple_stmt` returns it.
@(private="file")
is_in :: proc(p: Parser, n: Node_Id) -> bool {
	x, is_assign := p.tree.nodes[n].data.(syntax.Assign_Stmt)
	return is_assign && x.op == .In
}

@(private="file")
parse_switch :: proc(inout p: Parser) -> Node_Id {
	from := start(p)
	advance(inout p)
	level := p.expr_level
	p.expr_level = -1
	init, tag: Node_Id
	if kind(p) == .In {
		advance(inout p)
		blank := add(inout p, from, from+1, syntax.Ident{"_"})
		over := parse_expr(inout p, true)
		left := only(inout p, blank)
		right := only(inout p, over)
		tag = add(inout p, from, p.tree.nodes[over].end, syntax.Assign_Stmt{.In, left, right})
	} else if kind(p) != .Open_Brace {
		tag = parse_head_stmt(inout p, true)
		if is_separator(p) && !is_in(p, tag) {
			advance(inout p)
			init, tag = tag, 0
			if kind(p) != .Open_Brace { tag = parse_simple_stmt(inout p, true) }
		}
	}
	p.expr_level = level
	of_type := is_in(p, tag)
	if !of_type { tag = to_condition(inout p, tag, "switch expression") }

	skip_newline_before(inout p, .Open_Brace)
	open := start(p)
	clauses: [dynamic]Node_Id
	if expect(inout p, .Open_Brace) {
		for kind(p) == .Case { append(inout clauses, parse_case(inout p, of_type)) }
	}
	close := start(p)
	expect(inout p, .Close_Brace)
	to := end(p)
	stmts := list_of(inout p, clauses[:])
	body := add(inout p, open, to, syntax.Block_Stmt{open = open, close = close, stmts = stmts})
	if of_type { return add(inout p, from, to, syntax.Type_Switch_Stmt{tag = tag, body = body}) }
	return add(inout p, from, to, syntax.Switch_Stmt{init = init, cond = tag, body = body})
}

@(private="file")
parse_case :: proc(inout p: Parser, of_type: bool) -> Node_Id {
	from := start(p)
	advance(inout p)
	values: [dynamic]Node_Id
	if kind(p) != .Colon {
		ranges, ins := p.allow_range, p.allow_in
		p.allow_range = !of_type
		p.allow_in = !of_type
		values = parse_exprs(inout p, false)
		p.allow_range = ranges
		p.allow_in = ins
	}
	expect(inout p, .Colon)
	stmts := parse_stmts(inout p)
	list := list_of(inout p, values[:])
	return add(inout p, from, end(p), syntax.Case_Clause{list, stmts})
}

// ---- Expressions.

@(private="file")
parse_ident :: proc(inout p: Parser) -> Node_Id {
	t := p.tokens[p.at]
	if !expect(inout p, .Ident) { return 0 }
	return add(inout p, t.start, t.end, syntax.Ident{text_of(p.src, t)})
}

@(private="file")
parse_exprs :: proc(inout p: Parser, lhs: bool) -> [dynamic]Node_Id {
	list: [dynamic]Node_Id
	for {
		append(inout list, parse_expr(inout p, lhs))
		if !allow(inout p, .Comma) { return list }
	}
}

@(private="file")
parse_expr :: proc(inout p: Parser, lhs: bool) -> Node_Id { return parse_binary(inout p, lhs, 1) }

// Where a range may stand.
@(private="file")
parse_value :: proc(inout p: Parser) -> Node_Id {
	ranges := p.allow_range
	p.allow_range = true
	n := parse_expr(inout p, false)
	p.allow_range = ranges
	return n
}

@(private="file")
precedence :: proc(p: Parser) -> int {
	#partial switch kind(p) {
	case .Question, .If, .When, .Or_Else:     return 1
	case .Ellipsis, .Range_Half, .Range_Full: return 2 if p.allow_range else 0
	case .Cmp_Or:  return 3
	case .Cmp_And: return 4
	case .Cmp_Eq, .Not_Eq, .Lt, .Gt, .Lt_Eq, .Gt_Eq: return 5
	case .In, .Not_In:          return 6 if p.expr_level >= 0 || p.allow_in else 0
	case .Add, .Sub, .Or, .Xor: return 6
	case .Mul, .Quo, .Mod, .Mod_Mod, .And, .And_Not, .Shl, .Shr: return 7
	}
	return 0
}

@(private="file")
parse_binary :: proc(inout p: Parser, lhs: bool, least: int) -> Node_Id {
	expr := parse_unary(inout p, lhs)
	// `x if a else b if c else d` nests to the right, an operator to the left.
	for level := precedence(p); level >= least; level -= 1 {
		for !failed(p) && level > 0 && precedence(p) == level {
			k := kind(p)
			from := p.tree.nodes[expr].start
			advance(inout p)
			#partial switch k {
			case .Question, .If, .When:
				middle := parse_branch(inout p, lhs)
				if k == .When { skip_newline(inout p) }
				expect(inout p, .Colon if k == .Question else .Else)
				last := parse_branch(inout p, lhs)
				#partial switch k {
				case .Question: expr = add(inout p, from, end(p), syntax.Ternary_If_Expr{middle, expr, last})
				case .If:       expr = add(inout p, from, end(p), syntax.Ternary_If_Expr{expr, middle, last})
				case:           expr = add(inout p, from, end(p), syntax.Ternary_When_Expr{expr, middle, last})
				}
			case .Or_Else:
				other := parse_branch(inout p, lhs)
				expr = add(inout p, from, end(p), syntax.Or_Else_Expr{expr, other})
			case:
				right := parse_binary(inout p, false, level+1)
				if right == 0 { fail(inout p, "expected an operand") }
				wants_parentheses(inout p, expr, "a binary expression")
				wants_parentheses(inout p, right, "a binary expression")
				expr = add(inout p, from, end(p), syntax.Binary_Expr{op_of(k), expr, right})
			}
		}
	}
	return expr
}

@(private="file")
// Conditionals nest to the right, and every level of it takes stack.
parse_branch :: proc(inout p: Parser, lhs: bool) -> Node_Id {
	if p.depth >= MAX_NESTING {
		too_deep(inout p, start(p))
		return 0
	}
	p.depth += 1
	n := parse_expr(inout p, lhs)
	p.depth -= 1
	return n
}

@(private="file")
parse_unary :: proc(inout p: Parser, lhs: bool) -> Node_Id {
	if p.depth >= MAX_NESTING {
		too_deep(inout p, start(p))
		return 0
	}
	p.depth += 1
	n := parse_prefixed(inout p, lhs)
	p.depth -= 1
	return n
}

@(private="file")
parse_prefixed :: proc(inout p: Parser, lhs: bool) -> Node_Id {
	from := start(p)
	#partial switch k := kind(p); k {
	case .Transmute, .Cast:
		advance(inout p)
		expect(inout p, .Open_Paren)
		type := parse_type(inout p)
		expect(inout p, .Close_Paren)
		x := parse_unary(inout p, lhs)
		return add(inout p, from, p.tree.nodes[x].end, syntax.Type_Cast{type, x, k == .Transmute})
	case .Auto_Cast:
		advance(inout p)
		x := parse_unary(inout p, lhs)
		return add(inout p, from, p.tree.nodes[x].end, syntax.Unsupported{"`auto_cast`"})
	case .Add, .Sub, .Not, .Xor, .And:
		advance(inout p)
		if k == .Not { skip_newline(inout p) }
		x := parse_unary(inout p, lhs)
		wants_parentheses(inout p, x, "a unary expression")
		return add(inout p, from, p.tree.nodes[x].end, syntax.Unary_Expr{op_of(k), x})
	case .Increment, .Decrement:
		fail(inout p, fmt.aprintf("unary '%s' operator is not supported", current_text(p)))
		return 0
	case .Period:
		advance(inout p)
		if kind(p) != .Ident || declares_below(p) {
			fail_at(inout p, end(p), "expected a selector")
			return 0
		}
		field := parse_ident(inout p)
		return add(inout p, from, end(p), syntax.Implicit_Selector_Expr{field})
	}
	x := parse_operand(inout p, lhs)
	if x == 0 && !failed(p) {
		if p.allow_type { return 0 }
		fail(inout p, "expected an operand")
	}
	return parse_postfix(inout p, x, lhs, from)
}

// `f() or_return + 1` could be read in two ways, so that it has to be `(f() or_return) + 1`.
@(private="file")
wants_parentheses :: proc(inout p: Parser, x: Node_Id, where_: string) {
	node := p.tree.nodes[x]
	if _, ok := node.data.(syntax.Or_Return_Expr); ok { complain(inout p, node.start, fmt.aprintf("'or_return' within %s is not wrapped in parentheses (...)", where_)) }
}

// Whether the next line starts a declaration, so that the expression before it was not finished.
@(private="file")
declares_below :: proc(p: Parser) -> bool {
	if kind(p) != .Ident || p.tokens[p.at].line <= p.tokens[p.prev].line { return false }
	return peek(p).kind == .Colon && (peek(p, 2).kind == .Colon || peek(p, 2).kind == .Eq)
}

// Whether `{` after it starts a literal.
@(private="file")
is_literal_type :: proc(p: Parser, n: Node_Id) -> bool {
	#partial switch x in p.tree.nodes[n].data {
	case syntax.Ident, syntax.Selector_Expr, syntax.Array_Type, syntax.Struct_Type, syntax.Union_Type, syntax.Enum_Type,
		syntax.Dynamic_Array_Type, syntax.Map_Type, syntax.Call_Expr, syntax.Unsupported_Type: return true
	case syntax.Paren_Expr: return is_literal_type(p, x.expr)
	}
	return false
}

// What can follow an operand: calls, indices, selectors, `^`, literals.
@(private="file")
parse_postfix :: proc(inout p: Parser, operand: Node_Id, lhs: bool, from: int) -> Node_Id {
	x := operand
	for first := lhs; !failed(p); first = false {
		#partial switch kind(p) {
		case .Open_Paren:           wants_parentheses(inout p, x, "a call")
		case .Open_Bracket:         wants_parentheses(inout p, x, "an index expression")
		case .Period, .Arrow_Right: wants_parentheses(inout p, x, "a selector")
		case .Pointer: wants_parentheses(inout p, x, "a dereference")
		}
		#partial switch kind(p) {
		case .Open_Paren:   x = parse_call(inout p, x, from)
		case .Open_Bracket: x = parse_index(inout p, x, from)
		case .Period, .Arrow_Right:
			arrow := kind(p) == .Arrow_Right
			advance(inout p)
			#partial switch kind(p) {
			case .Ident:
				if declares_below(p) {
					fail_at(inout p, end(p), "expected a selector")
					return 0
				}
				field := parse_ident(inout p)
				x = add(inout p, from, end(p), syntax.Selector_Expr{x, field})
				if arrow { refuse(inout p, x, "this expression") }
			case .Open_Paren:
				advance(inout p)
				type := parse_type(inout p)
				expect(inout p, .Close_Paren)
				x = add(inout p, from, end(p), syntax.Type_Assertion{x, type})
			case .Question:
				advance(inout p)
				type := add(inout p, end(p)-1, end(p), syntax.Unary_Expr{.Question, 0})
				x = add(inout p, from, end(p), syntax.Type_Assertion{x, type})
			case: fail(inout p, "expected a selector")
			}
		case .Pointer:
			advance(inout p)
			x = add(inout p, from, end(p), syntax.Deref_Expr{x})
		case .Or_Return:
			advance(inout p)
			x = add(inout p, from, end(p), syntax.Or_Return_Expr{x})
		case .Or_Break, .Or_Continue:
			advance(inout p)
			allow(inout p, .Ident)
			x = add(inout p, from, end(p), syntax.Unsupported{"`or_break` and `or_continue`"})
		case .Open_Brace:
			if first || p.expr_level < 0 || !is_literal_type(p, x) { return x }
			x = parse_literal(inout p, x, from)
		case .Increment, .Decrement:
			if lhs { return x }
			fail(inout p, fmt.aprintf("postfix '%s' operator is not supported", current_text(p)))
		case: return x
		}
	}
	return 0
}

// The arguments of a call of `callee`.
@(private="file")
parse_call :: proc(inout p: Parser, callee: Node_Id, from: int) -> Node_Id {
	level := p.expr_level
	p.expr_level = 0
	expect(inout p, .Open_Paren)
	args: [dynamic]Node_Id
	spread := false
	for kind(p) != .Close_Paren && kind(p) != .EOF && !declares_below(p) {
		at := start(p)
		here := allow(inout p, .Ellipsis)
		arg := parse_expr(inout p, false)
		if kind(p) == .Eq {
			if here { complain(inout p, at, "'..' must be applied to value rather than a field name") }
			advance(inout p)
			value := parse_value(inout p)
			arg = add(inout p, p.tree.nodes[arg].start, p.tree.nodes[value].end, syntax.Field_Value{arg, value})
		} else if spread {
			complain(inout p, at, "Positional arguments are not allowed after '..'")
		}
		spread ||= here
		append(inout args, arg)
		if !allow(inout p, .Comma) { break }
	}
	p.expr_level = level
	skip_newline(inout p)
	expect(inout p, .Close_Paren)
	list := list_of(inout p, args[:])
	return add(inout p, from, end(p), syntax.Call_Expr{callee, list, spread})
}

// An index, or a slice.
@(private="file")
parse_index :: proc(inout p: Parser, x: Node_Id, from: int) -> Node_Id {
	ranges := p.allow_range
	p.allow_range = false
	p.expr_level += 1
	advance(inout p)
	low, high: Node_Id
	if kind(p) != .Colon { low = parse_expr(inout p, false) }
	k := kind(p)
	#partial switch k {
	case .Ellipsis, .Range_Half, .Range_Full: fail(inout p, "expected a colon, not a range")
	case .Colon, .Comma:
		advance(inout p)
		if kind(p) != .Close_Bracket { high = parse_expr(inout p, false) }
	}
	p.expr_level -= 1
	p.allow_range = ranges
	expect(inout p, .Close_Bracket)
	#partial switch k {
	case .Colon: return add(inout p, from, end(p), syntax.Slice_Expr{x, low, high})
	case .Comma: return add(inout p, from, end(p), syntax.Unsupported{"this expression"})
	}
	return add(inout p, from, end(p), syntax.Index_Expr{x, low})
}

// `{ ... }` of a literal of `type`, or of the type that is expected there.
@(private="file")
parse_literal :: proc(inout p: Parser, type: Node_Id, from: int) -> Node_Id {
	level := p.expr_level
	p.expr_level = 0
	expect(inout p, .Open_Brace)
	elems := parse_elems(inout p)
	p.expr_level = level
	expect(inout p, .Close_Brace)
	return add(inout p, from, end(p), syntax.Comp_Lit{type, elems})
}

// Values and `name = value` up to a `}`.
@(private="file")
parse_elems :: proc(inout p: Parser) -> List {
	elems: [dynamic]Node_Id
	for kind(p) != .Close_Brace && kind(p) != .EOF && !declares_below(p) {
		elem := parse_value(inout p)
		if allow(inout p, .Eq) {
			value := parse_value(inout p)
			elem = add(inout p, p.tree.nodes[elem].start, p.tree.nodes[value].end, syntax.Field_Value{elem, value})
		}
		append(inout elems, elem)
		if !allow(inout p, .Comma) { break }
	}
	skip_newline(inout p)
	return list_of(inout p, elems[:])
}

// 0 if nothing here can start an operand.
@(private="file")
parse_operand :: proc(inout p: Parser, lhs: bool) -> Node_Id {
	t := p.tokens[p.at]
	from := t.start
	#partial switch t.kind {
	case .Ident:
		if !lhs && declares_below(p) {
			fail_at(inout p, end(p), "expected an operand")
			return 0
		}
		return parse_ident(inout p)
	case .Integer: return parse_basic(inout p, .Integer)
	case .Float:   return parse_basic(inout p, .Float)
	case .Imag:    return parse_basic(inout p, .Imaginary)
	case .Rune:    return parse_basic(inout p, .Rune)
	case .String:  return parse_basic(inout p, .String)
	case .Undef:
		advance(inout p)
		return add(inout p, from, t.end, syntax.Undef{})
	case .Context:
		advance(inout p)
		return add(inout p, from, t.end, syntax.Unsupported{"`context`"})
	case .Open_Brace: return 0 if lhs else parse_literal(inout p, 0, from)
	case .Open_Paren:
		advance(inout p)
		level := p.expr_level
		p.expr_level = max(level, 0) + 1
		if p.tokens[p.at].newline { advance(inout p) }
		x := parse_expr(inout p, false)
		p.expr_level = level
		if x == 0 { fail(inout p, "expected an operand") }
		expect(inout p, .Close_Paren)
		return add(inout p, from, end(p), syntax.Paren_Expr{x})
	case .Hash: return parse_directive(inout p, lhs)
	case .Proc: return parse_proc(inout p)
	}
	return parse_type_operand(inout p)
}

@(private="file")
parse_basic :: proc(inout p: Parser, k: syntax.Literal_Kind) -> Node_Id {
	t := p.tokens[p.at]
	advance(inout p)
	return add(inout p, t.start, t.end, syntax.Basic_Lit{k, text_of(p.src, t)})
}

// The path in the arguments of `#load("path", string)`, or zero if they are anything else.
@(private="file")
loaded_path :: proc(p: Parser, n: Node_Id) -> Node_Id {
	call, is_call := p.tree.nodes[n].data.(syntax.Call_Expr)
	if !is_call || call.args.count != 2 || call.spread { return 0 }
	path, is_literal := p.tree.nodes[p.tree.links[call.args.first]].data.(syntax.Basic_Lit)
	type, is_name := p.tree.nodes[p.tree.links[call.args.first+1]].data.(syntax.Ident)
	fits := is_literal && path.kind == .String && len(path.text) > 2 && is_name && type.name == "string"
	return p.tree.links[call.args.first] if fits else 0
}

// An expression that starts with a directive.
@(private="file")
parse_directive :: proc(inout p: Parser, lhs: bool) -> Node_Id {
	from := start(p)
	advance(inout p)
	name := ident(p.src, p.tokens[p.at])
	at := start(p)
	if !expect(inout p, .Ident) { return 0 }
	switch name {
	case "type":
		type := parse_type(inout p)
		return add(inout p, from, p.tree.nodes[type].end, syntax.Helper_Type{type})
	case "file", "directory", "line", "procedure", "caller_location", "branch_location", "caller_expression",
		"location", "exists", "load_directory", "load_hash", "hash", "assert", "panic", "defined", "config":
		return add(inout p, from, end(p), syntax.Unsupported{p.src[from:at+len(name)]})
	case "load":
		if kind(p) != .Open_Paren { return add(inout p, from, end(p), syntax.Unsupported{p.src[from:at+len(name)]}) }
		n := parse_call(inout p, 0, from)
		if failed(p) { return n }
		to := p.tree.nodes[n].end
		path := loaded_path(p, n)
		if path == 0 { return add(inout p, from, to, syntax.Unsupported{"`#load` other than `#load(\"path\", string)`"}) }
		return add(inout p, from, to, syntax.Load_Expr{path = path})
	case "soa", "simd", "sparse":
		type := parse_type(inout p)
		return add(inout p, p.tree.nodes[type].start, p.tree.nodes[type].end, syntax.Unsupported_Type{"tagged array types"})
	case "partial":
		x := parse_expr(inout p, lhs)
		refuse(inout p, x, "a directive on a literal")
		return x
	case "bounds_check", "no_bounds_check", "type_assert", "no_type_assert": return parse_expr(inout p, lhs) // checks stay on
	case "force_inline", "force_no_inline", "must_tail":
		x := parse_unary(inout p, lhs)
		called := x
		for {
			if r, ok := p.tree.nodes[called].data.(syntax.Or_Return_Expr); ok { called = r.expr } else { break }
		}
		#partial switch _ in p.tree.nodes[called].data {
		case syntax.Call_Expr, syntax.Proc_Lit, syntax.Unsupported:
		case: complain(inout p, at, fmt.aprintf("'%s' must be followed by a procedure literal or call", name))
		}
		return x
	case "row_major", "column_major":
		fail_at(inout p, from, "`matrix`", .Unreadable)
		return 0
	case "relative":
		fail_at(inout p, from, "relative pointers", .Unreadable)
		return 0
	}
	fail_at(inout p, at, fmt.aprintf("unknown directive '#%s'", name))
	return 0
}

// ---- Types.

@(private="file")
parse_type :: proc(inout p: Parser) -> Node_Id {
	n := parse_optional_type(inout p)
	if n == 0 { fail(inout p, "expected a type") }
	return n
}

@(private="file")
parse_optional_type :: proc(inout p: Parser) -> Node_Id {
	if p.depth >= MAX_NESTING {
		too_deep(inout p, start(p))
		return 0
	}
	p.depth += 1
	types, level := p.allow_type, p.expr_level
	p.allow_type = true
	p.expr_level = -1
	from := start(p)
	x := parse_operand(inout p, true)
	if x != 0 { x = parse_postfix(inout p, x, true, from) }
	p.allow_type = types
	p.expr_level = level
	p.depth -= 1
	return x
}

@(private="file")
parse_type_operand :: proc(inout p: Parser) -> Node_Id {
	t := p.tokens[p.at]
	from := t.start
	#partial switch t.kind {
	case .Distinct:
		advance(inout p)
		type := parse_type(inout p)
		return add(inout p, from, p.tree.nodes[type].end, syntax.Distinct_Type{type})
	case .Dollar:
		advance(inout p)
		name := ident(p.src, p.tokens[p.at])
		if name == "_" { complain(inout p, start(p), "invalid polymorphic type definition with a blank identifier") }
		expect(inout p, .Ident)
		to := end(p)
		special: Node_Id
		if allow(inout p, .Quo) {
			special = parse_type(inout p)
			to = p.tree.nodes[special].end
		}
		return add(inout p, from, to, syntax.Poly_Type{name, special})
	case .Typeid:
		advance(inout p)
		return add(inout p, from, t.end, syntax.Typeid_Type{})
	case .Pointer:
		advance(inout p)
		elem := parse_type(inout p)
		return add(inout p, from, p.tree.nodes[elem].end, syntax.Pointer_Type{elem})
	case .Open_Bracket: return parse_array_type(inout p)
	case .Map:
		advance(inout p)
		expect(inout p, .Open_Bracket)
		key := parse_type(inout p)
		expect(inout p, .Close_Bracket)
		value := parse_type(inout p)
		return add(inout p, from, p.tree.nodes[value].end, syntax.Map_Type{key, value})
	case .Struct: return parse_struct(inout p)
	case .Union:  return parse_union(inout p)
	case .Enum:
		advance(inout p)
		base: Node_Id
		if kind(p) != .Open_Brace { base = parse_type(inout p) }
		skip_newline_before(inout p, .Open_Brace)
		expect(inout p, .Open_Brace)
		fields := parse_elems(inout p)
		for i in fields.first..<fields.first+fields.count {
			id := p.tree.links[i]
			if x, valued := p.tree.nodes[id].data.(syntax.Field_Value); valued { id = x.field }
			require_name(inout p, id, "an enum value")
		}
		expect(inout p, .Close_Brace)
		return add(inout p, from, end(p), syntax.Enum_Type{base, fields})
	case .Bit_Set:
		advance(inout p)
		expect(inout p, .Open_Bracket)
		parse_value(inout p)
		if allow(inout p, .Semicolon) { parse_type(inout p) }
		expect(inout p, .Close_Bracket)
		return add(inout p, from, end(p), syntax.Unsupported_Type{"`bit_set`"})
	case .Matrix:    fail_at(inout p, from, "`matrix`", .Unreadable)
	case .Bit_Field: fail_at(inout p, from, "`bit_field`", .Unreadable)
	case .Asm:       fail_at(inout p, from, "this syntax", .Unreadable)
	}
	return 0
}

// `[]T`, `[N]T`, `[?]T`, `[^]T`, `[dynamic]T`.
@(private="file")
parse_array_type :: proc(inout p: Parser) -> Node_Id {
	from := start(p)
	advance(inout p)
	size: Node_Id
	k := kind(p)
	bounded := false
	#partial switch k {
	case .Close_Bracket:
	case .Pointer: advance(inout p)
	case .Dynamic:
		advance(inout p)
		bounded = allow(inout p, .Semicolon)
		if bounded { parse_expr(inout p, false) }
	case .Question:
		size = add(inout p, start(p), start(p)+1, syntax.Unary_Expr{.Question, 0})
		advance(inout p)
	case:
		p.expr_level += 1
		size = parse_expr(inout p, false)
		p.expr_level -= 1
	}
	expect(inout p, .Close_Bracket)
	elem := parse_type(inout p)
	to := p.tree.nodes[elem].end
	if bounded { return add(inout p, from, to, syntax.Unsupported_Type{"fixed-capacity dynamic arrays"}) }
	#partial switch k {
	case .Pointer: return add(inout p, from, to, syntax.Multi_Pointer_Type{elem})
	case .Dynamic: return add(inout p, from, to, syntax.Dynamic_Array_Type{elem})
	}
	return add(inout p, from, to, syntax.Array_Type{size, elem})
}

// What can stand between `struct` or `union` and `{`. Says which kinds of thing were there.
@(private="file")
Record_Head :: struct { params: List, is_generic, layout, traits, no_nil, shared_nil, has_where: bool }

@(private="file")
parse_record_head :: proc(inout p: Parser) -> Record_Head {
	h: Record_Head
	if allow(inout p, .Open_Paren) {
		h.is_generic = true
		at := start(p)
		h.params = parse_fields(inout p, .Close_Paren, .Poly_Params)
		if h.params.count == 0 { complain(inout p, at, "expected at least 1 polymorphic parameter") }
		expect(inout p, .Close_Paren)
	}
	level := p.expr_level
	p.expr_level = -1
	for allow(inout p, .Hash) {
		name := ident(p.src, p.tokens[p.at])
		at := start(p)
		expect(inout p, .Ident)
		switch name {
		case "packed", "raw_union": h.layout = true
		case "align", "field_align", "min_field_align", "max_field_align":
			h.layout = true
			parse_expr(inout p, true)
		case "no_copy", "all_or_none", "simple": h.traits = true
		case "no_nil":     h.no_nil = true
		case "shared_nil": h.shared_nil = true
		case: complain(inout p, at, fmt.aprintf("invalid struct or union tag '#%s'", name))
		}
	}
	h.has_where = parse_where(inout p)
	p.expr_level = level
	skip_newline_before(inout p, .Open_Brace)
	return h
}

@(private="file")
parse_where :: proc(inout p: Parser) -> bool {
	skip_newline_before(inout p, .Where)
	if !allow(inout p, .Where) { return false }
	level := p.expr_level
	p.expr_level = -1
	parse_exprs(inout p, false)
	p.expr_level = level
	return true
}

@(private="file")
parse_struct :: proc(inout p: Parser) -> Node_Id {
	from := start(p)
	advance(inout p)
	h := parse_record_head(inout p)
	expect(inout p, .Open_Brace)
	fields := parse_fields(inout p, .Close_Brace, .Struct)
	expect(inout p, .Close_Brace)
	n := add(inout p, from, end(p), syntax.Struct_Type{h.params, fields, h.is_generic})
	if h.layout { refuse(inout p, n, "struct layout directives") }
	if h.traits || h.no_nil || h.shared_nil { refuse(inout p, n, "a struct directive") }
	if h.has_where { refuse(inout p, n, "a `where` clause") }
	return n
}

@(private="file")
parse_union :: proc(inout p: Parser) -> Node_Id {
	from := start(p)
	advance(inout p)
	h := parse_record_head(inout p)
	expect(inout p, .Open_Brace)
	variants: [dynamic]Node_Id
	for kind(p) != .Close_Brace && kind(p) != .EOF {
		append(inout variants, parse_type(inout p))
		if !allow(inout p, .Comma) { break }
	}
	skip_newline(inout p)
	expect(inout p, .Close_Brace)
	list := list_of(inout p, variants[:])
	n := add(inout p, from, end(p), syntax.Union_Type{list, h.no_nil})
	if h.is_generic || h.layout || h.traits || h.shared_nil || h.has_where { refuse(inout p, n, "this kind of union") }
	return n
}

// A literal, a type, or a group.
@(private="file")
parse_proc :: proc(inout p: Parser) -> Node_Id {
	from := start(p)
	advance(inout p)
	if allow(inout p, .Open_Brace) {
		if kind(p) == .Close_Brace { complain(inout p, from, "expected at least 1 argument in procedure group") }
		for kind(p) != .Close_Brace && kind(p) != .EOF {
			parse_expr(inout p, false)
			if allow(inout p, .Where) { parse_expr(inout p, false) }
			if !allow(inout p, .Comma) { break }
		}
		skip_newline(inout p)
		expect(inout p, .Close_Brace)
		return add(inout p, from, end(p), syntax.Unsupported{"procedure groups"})
	}
	type := parse_signature(inout p, from)
	where_at := start(p)
	has_where := parse_where(inout p)
	tags: [dynamic]string
	for kind(p) == .Hash {
		tag := start(p)
		advance(inout p)
		name := ident(p.src, p.tokens[p.at])
		switch name {
		case "bounds_check", "no_bounds_check", "optional_ok", "optional_allocator_error", "type_assert", "no_type_assert":
			append(inout tags, p.src[tag:start(p)+len(name)])
		case: complain(inout p, start(p), fmt.aprintf("unknown procedure type tag #%s", name))
		}
		expect(inout p, .Ident)
	}
	if p.allow_type && p.expr_level < 0 || !starts_proc_body(inout p) {
		if len(tags) > 0 { complain(inout p, from, "a procedure type cannot have suffix tags") }
		if has_where { complain(inout p, where_at, "'where' clauses are not allowed on procedure types") }
		return type
	}
	body: Node_Id
	if kind(p) == .Do {
		fail(inout p, "'do' for procedure bodies is not allowed, prefer {}")
	} else if !allow(inout p, .Undef) {
		outer := p.in_proc
		p.in_proc = true
		body = parse_body(inout p)
		p.in_proc = outer
	}
	n := add(inout p, from, end(p), syntax.Proc_Lit{type, body})
	if has_where { refuse(inout p, n, "a `where` clause") }
	for tag in tags { refuse(inout p, n, tag) }
	return n
}

@(private="file")
starts_proc_body :: proc(inout p: Parser) -> bool {
	skip_newline_before(inout p, .Open_Brace)
	return kind(p) == .Open_Brace || kind(p) == .Undef || kind(p) == .Do
}

// `"convention" (parameters) -> results`
@(private="file")
parse_signature :: proc(inout p: Parser, from: int) -> Node_Id {
	convention := ""
	if kind(p) == .String {
		convention = text_of(p.src, p.tokens[p.at])
		if len(convention) == 2 { complain(inout p, start(p), fmt.aprintf("unknown calling convention '%s'", convention)) }
		advance(inout p)
	}
	expect(inout p, .Open_Paren)
	p.expr_level += 1
	params := parse_fields(inout p, .Close_Paren, .Params)
	p.expr_level -= 1
	skip_newline(inout p)
	expect(inout p, .Close_Paren)

	results: List
	diverges := false
	if allow(inout p, .Arrow_Right) {
		if allow(inout p, .Not) {
			diverges = true
		} else if allow(inout p, .Open_Paren) {
			results = parse_fields(inout p, .Close_Paren, .Results)
			skip_newline(inout p)
			expect(inout p, .Close_Paren)
		} else {
			type := parse_type(inout p)
			node := p.tree.nodes[type]
			field := add(inout p, node.start, node.end, syntax.Field{type = type})
			results = only(inout p, field)
		}
	}
	generic := has_generic_field(p, params, true) || has_generic_field(p, results, false)
	n := add(inout p, from, end(p), syntax.Proc_Type{convention, params, results, generic})
	if diverges { refuse(inout p, n, "the result type `!`") }
	return n
}

@(private="file")
has_generic_field :: proc(p: Parser, l: List, names: bool) -> bool {
	for i in 0..<l.count {
		f, _ := p.tree.nodes[p.tree.links[l.first+i]].data.(syntax.Field)
		if is_generic(p, f.type) { return true }
		if !names || f.type == 0 { continue }
		for j in 0..<f.names.count {
			if _, is_poly := p.tree.nodes[p.tree.links[f.names.first+j]].data.(syntax.Poly_Type); is_poly { return true }
		}
	}
	return false
}

@(private="file")
is_generic :: proc(p: Parser, n: Node_Id) -> bool {
	#partial switch x in p.tree.nodes[n].data {
	case syntax.Poly_Type:          return true
	case syntax.Proc_Type:          return x.generic
	case syntax.Pointer_Type:       return is_generic(p, x.elem)
	case syntax.Multi_Pointer_Type: return is_generic(p, x.elem)
	case syntax.Array_Type:         return is_generic(p, x.len) || is_generic(p, x.elem)
	case syntax.Dynamic_Array_Type: return is_generic(p, x.elem)
	case syntax.Map_Type:           return is_generic(p, x.key) || is_generic(p, x.value)
	}
	return false
}

@(private="file")
Fields_Of :: enum u8 { Struct, Poly_Params, Params, Results }

// Flags in front of a field.
@(private="file")
Prefix :: struct { uses, varies, other: bool }

@(private="file")
parse_prefixes :: proc(inout p: Parser) -> Prefix {
	x: Prefix
	for {
		if allow(inout p, .Using) {
			x.uses = true
			continue
		}
		if kind(p) != .Hash || peek(p).kind != .Ident { return x }
		name := text_of(p.src, peek(p))
		switch name {
		case "simd", "type", "row_major", "column_major", "sparse", "soa": return x
		case "subtype":  x.uses = true
		case "c_vararg": x.varies = true
		case "no_alias", "const", "any_int", "soa_split", "by_ptr", "no_broadcast", "no_capture": x.other = true
		case:
			advance(inout p)
			fail(inout p, fmt.aprintf("unknown prefix kind '#%s'", name))
			return x
		}
		advance(inout p)
		advance(inout p)
	}
}

@(private="file")
Named_Prefix :: struct { node: Node_Id, prefix: Prefix }

// The fields of a struct, or parameters, up to `follow`: `a, b: T, c: U = 1`, or only types.
@(private="file")
parse_fields :: proc(inout p: Parser, follow: Token_Kind, of: Fields_Of) -> List {
	fields: [dynamic]Node_Id
	first: [dynamic]Named_Prefix
	for kind(p) != follow && kind(p) != .Colon && kind(p) != .EOF {
		prefix := parse_prefixes(inout p)
		append(inout first, Named_Prefix{parse_field_type(inout p, of), prefix})
		if !allow_separator(inout p) { break }
	}
	if kind(p) != .Colon {
		// These were types.
		for i in 0..<len(first) {
			node := p.tree.nodes[first[i].node]
			name := add(inout p, node.start, node.start+1, syntax.Ident{"_"})
			names := only(inout p, name)
			append(inout fields, finish_field(inout p, of, names, first[i].node, 0, first[i].prefix))
		}
		return list_of(inout p, fields[:])
	}

	names: [dynamic]Node_Id
	prefix: Prefix
	if len(first) > 0 { prefix = first[0].prefix }
	for f in first {
		node := p.tree.nodes[f.node]
		poly, is_poly := node.data.(syntax.Poly_Type)
		_, is_ident := node.data.(syntax.Ident)
		if !is_ident && !is_poly { complain(inout p, node.start, "expected an identifier") }
		if is_poly && of != .Params && of != .Poly_Params { complain(inout p, node.start, "expected a non-polymorphic identifier") }
		if is_poly && poly.specialization != 0 { complain(inout p, node.start, "expected a polymorphic identifier without an specialization") }
		append(inout names, f.node)
	}
	if p.tokens[p.prev].kind == .Comma { complain(inout p, end(p)-1, "trailing comma before a colon is not allowed") }
	if len(names) == 0 { fail(inout p, "empty field declaration") }
	for {
		n, more := parse_field(inout p, of, names[:], prefix)
		append(inout fields, n)
		if !more || kind(p) == follow || kind(p) == .EOF || kind(p) == .Semicolon { break }
		prefix = parse_prefixes(inout p)
		names = parse_field_names(inout p, of)
	}
	return list_of(inout p, fields[:])
}

@(private="file")
parse_field_names :: proc(inout p: Parser, of: Fields_Of) -> [dynamic]Node_Id {
	names: [dynamic]Node_Id
	for {
		from := start(p)
		if (of == .Params || of == .Poly_Params) && allow(inout p, .Dollar) {
			name := ident(p.src, p.tokens[p.at])
			expect(inout p, .Ident)
			append(inout names, add(inout p, from, end(p), syntax.Poly_Type{name, 0}))
		} else {
			append(inout names, parse_ident(inout p))
		}
		if !allow(inout p, .Comma) { return names }
	}
}

// The part of a field from its colon on.
@(private="file")
parse_field :: proc(inout p: Parser, of: Fields_Of, names: []Node_Id, prefix: Prefix) -> (n: Node_Id, more: bool) {
	expect(inout p, .Colon)
	type, value: Node_Id
	if kind(p) != .Eq { type = parse_field_type(inout p, of) }
	if allow(inout p, .Eq) {
		at := start(p)
		value = parse_expr(inout p, false)
		if of == .Struct { complain(inout p, at, "default parameters are not allowed for structs") }
		if len(names) > 1 { complain(inout p, at, "default parameters can only be applied to single values") }
	} else if kind(p) == .String {
		if of != .Struct { complain(inout p, start(p), "Field tags are only allowed within structures") }
		advance(inout p)
	}
	more = allow_separator(inout p)
	if failed(p) { return 0, false }
	list := list_of(inout p, names)
	return finish_field(inout p, of, list, type, value, prefix), more
}

@(private="file")
finish_field :: proc(inout p: Parser, of: Fields_Of, names: List, type, value: Node_Id, prefix: Prefix) -> Node_Id {
	if failed(p) { return 0 }
	from := p.tree.nodes[p.tree.links[names.first]].start
	n := add(inout p, from, p.tree.nodes[value if value != 0 else type].end, syntax.Field{names, type, value})
	if prefix.uses { refuse(inout p, n, "`using` fields") }
	if prefix.varies { refuse(inout p, n, "variadic parameters") }
	if prefix.other { refuse(inout p, n, "a parameter directive") }
	return n
}

// A type, and in parameters also `..T` and `typeid/T`.
@(private="file")
parse_field_type :: proc(inout p: Parser, of: Fields_Of) -> Node_Id {
	from := start(p)
	if of != .Struct && of != .Poly_Params && allow(inout p, .Ellipsis) {
		type := parse_type(inout p)
		return add(inout p, p.tree.nodes[type].start, p.tree.nodes[type].end, syntax.Unsupported_Type{"variadic parameters"})
	}
	if kind(p) != .Typeid || (of != .Params && of != .Poly_Params) { return parse_type(inout p) }
	advance(inout p)
	special: Node_Id
	if allow(inout p, .Quo) { special = parse_type(inout p) }
	n := add(inout p, from, end(p), syntax.Typeid_Type{})
	if special != 0 { refuse(inout p, n, "a specialized `typeid`") }
	return n
}

// The comma after a field. A line break is as good only before what closes the list.
@(private="file")
allow_separator :: proc(inout p: Parser) -> bool {
	if allow(inout p, .Comma) { return true }
	if kind(p) != .Semicolon { return false }
	next := peek(p).kind
	if p.tokens[p.at].newline && (next == .Close_Brace || next == .Close_Paren) {
		advance(inout p)
		return true
	}
	fail_at(inout p, end(p), fmt.aprintf("expected a comma, got '%s'", current_text(p)))
	return false
}

// ---- Tokens.

// The operator of an expression, or the one inside a compound assignment.
@(private)
op_of :: proc(k: Token_Kind) -> Op {
	#partial switch k {
	case .Add, .Add_Eq:          return .Add
	case .Sub, .Sub_Eq:          return .Sub
	case .Mul, .Mul_Eq:          return .Mul
	case .Quo, .Quo_Eq:          return .Quo
	case .Mod, .Mod_Eq:          return .Mod
	case .Mod_Mod, .Mod_Mod_Eq:  return .Mod_Mod
	case .And, .And_Eq:          return .And
	case .Or, .Or_Eq:            return .Or
	case .Xor, .Xor_Eq:          return .Xor
	case .And_Not, .And_Not_Eq:  return .And_Not
	case .Shl, .Shl_Eq:          return .Shl
	case .Shr, .Shr_Eq:          return .Shr
	case .Cmp_And, .Cmp_And_Eq:  return .Cmp_And
	case .Cmp_Or, .Cmp_Or_Eq:    return .Cmp_Or
	case .Cmp_Eq:                return .Cmp_Eq
	case .Not_Eq:                return .Not_Eq
	case .Lt:                    return .Lt
	case .Gt:                    return .Gt
	case .Lt_Eq:                 return .Lt_Eq
	case .Gt_Eq:                 return .Gt_Eq
	case .Not:                   return .Not
	case .In:                    return .In
	case .Not_In:                return .Not_In
	case .Range_Half:            return .Range_Half
	case .Range_Full, .Ellipsis: return .Range_Full
	}
	return .None
}

// How messages name what they miss.
@(private="file")
token_text :: proc(k: Token_Kind) -> string {
	#partial switch k {
	case .Ident:         return "identifier"
	case .String:        return "string"
	case .Eq:            return "="
	case .Open_Paren:    return "("
	case .Close_Paren:   return ")"
	case .Open_Bracket:  return "["
	case .Close_Bracket: return "]"
	case .Open_Brace:    return "{"
	case .Close_Brace:   return "}"
	case .Colon:         return ":"
	case .Else:          return "else"
	case .For:           return "for"
	}
	return "another token"
}

// How messages name what is there instead.
@(private="file")
current_text :: proc(p: Parser) -> string {
	t := p.tokens[p.at]
	#partial switch t.kind {
	case .EOF:     return "EOF"
	case .Ident:   return "identifier"
	case .Integer: return "integer"
	case .Float:   return "float"
	case .Imag:    return "imaginary"
	case .Rune:    return "rune"
	case .String:  return "string"
	}
	return "newline" if t.newline else text_of(p.src, t)
}
