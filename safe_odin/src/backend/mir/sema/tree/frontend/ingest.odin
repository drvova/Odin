// The one place that knows `core:odin/ast`: turns the stock parser's pointer graph into a flat
// `syntax.Tree`, after which nothing refers to the graph any more.
package frontend

import "core:fmt"
import "core:odin/ast"
import "core:odin/tokenizer"
import "syntax"

// Deeper source is refused here, so that walking a tree cannot exhaust the stack.
@(private="file") MAX_NESTING :: 1000

@(private="file")
Ingest :: struct {
	sink:    ^Sink,
	file:    ^File,
	imports: [dynamic]Node_Id,
	depth:   int,
	refused: bool,
}

@(private)
ingest :: proc(sink: ^Sink, file: ^File, f: ^ast.File) {
	g := Ingest{sink = sink, file = file}
	file.syntax = syntax.make_tree()
	file.syntax.decls = add_list(&g, f.decls[:])
	file.syntax.imports = links(&g, g.imports[:])
	delete(g.imports)
}

@(private="file")
links :: proc(g: ^Ingest, ids: []Node_Id) -> List {
	first := len(g.file.syntax.links)
	append(&g.file.syntax.links, ..ids)
	return {u32(first), u32(len(ids))}
}

@(private="file")
add_list :: proc(g: ^Ingest, nodes: []^$T) -> List {
	ids := make([]Node_Id, len(nodes), context.temp_allocator)
	for n, i in nodes { ids[i] = add(g, n) }
	return links(g, ids)
}

@(private="file")
add_attributes :: proc(g: ^Ingest, attributes: []^ast.Attribute) -> List {
	ids := make([dynamic]Node_Id, context.temp_allocator)
	for a in attributes { for e in a.elems { append(&ids, add(g, e)) } }
	return links(g, ids[:])
}

@(private="file")
add_fields :: proc(g: ^Ingest, l: ^ast.Field_List) -> List {
	return add_list(g, l.list) if l != nil else {}
}

// Nothing the parser understood is dropped in silence. The type checker reports it with the rest.
@(private="file")
refuse :: proc(g: ^Ingest, n: ^ast.Node, present: bool, what: string) {
	if present { append(&g.file.refused, Refusal{span_of(g.file, n), what}) }
}

@(private="file")
span_of :: proc(file: ^File, n: ^ast.Node) -> Span {
	start := clamp(n.pos.offset, 0, len(file.src))
	end := clamp(n.end.offset, start, len(file.src))
	if end == start { end = min(start+1, len(file.src)) }
	return {file.path, start, end}
}

@(private="file")
add :: proc(g: ^Ingest, n: ^ast.Node) -> Node_Id {
	if n == nil { return 0 }
	span := span_of(g.file, n)
	if g.depth >= MAX_NESTING {
		if !g.refused {
			help(error(g.sink, "E0658", span, fmt.aprintf("code nested more than %d levels deep: not supported by Safe Odin", MAX_NESTING), "too deep"), "name intermediate results, or move the inner part into a procedure")
		}
		g.refused = true
		return 0
	}
	g.depth += 1
	defer g.depth -= 1
	data := data_of(g, n)
	id := Node_Id(len(g.file.syntax.nodes))
	append(&g.file.syntax.nodes, syntax.Node{span.start, span.end, data})
	if _, is_import := data.(syntax.Import_Decl); is_import { append(&g.imports, id) }
	return id
}

@(private="file")
data_of :: proc(g: ^Ingest, n: ^ast.Node) -> Data {
	switch x in n.derived {
	// Expressions.
	case ^ast.Bad_Expr, ^ast.Bad_Stmt, ^ast.Bad_Decl: return syntax.Bad_Expr{}
	case ^ast.Ident:           return syntax.Ident{x.name}
	case ^ast.Undef:           return syntax.Undef{}
	case ^ast.Paren_Expr:      return syntax.Paren_Expr{add(g, x.expr)}
	case ^ast.Deref_Expr:      return syntax.Deref_Expr{add(g, x.expr)}
	case ^ast.Selector_Expr:   return syntax.Selector_Expr{add(g, x.expr), add(g, x.field)}
	case ^ast.Index_Expr:      return syntax.Index_Expr{add(g, x.expr), add(g, x.index)}
	case ^ast.Slice_Expr:      return syntax.Slice_Expr{add(g, x.expr), add(g, x.low), add(g, x.high)}
	case ^ast.Call_Expr:       return syntax.Call_Expr{add(g, x.expr), add_list(g, x.args), x.ellipsis.kind != .Invalid}
	case ^ast.Field_Value:     return syntax.Field_Value{add(g, x.field), add(g, x.value)}
	case ^ast.Or_Else_Expr:    return syntax.Or_Else_Expr{add(g, x.x), add(g, x.y)}
	case ^ast.Ternary_If_Expr: return syntax.Ternary_If_Expr{add(g, x.x), add(g, x.cond), add(g, x.y)}
	case ^ast.Type_Assertion:  return syntax.Type_Assertion{add(g, x.expr), add(g, x.type)}
	case ^ast.Type_Cast:       return syntax.Type_Cast{add(g, x.type), add(g, x.expr), x.tok.kind == .Transmute}
	case ^ast.Ternary_When_Expr:      return syntax.Ternary_When_Expr{add(g, x.x), add(g, x.cond), add(g, x.y)}
	case ^ast.Implicit_Selector_Expr: return syntax.Implicit_Selector_Expr{add(g, x.field)}
	case ^ast.Basic_Lit:
		kind: syntax.Literal_Kind
		#partial switch x.tok.kind {
		case .Integer: kind = .Integer
		case .Float:   kind = .Float
		case .Rune:    kind = .Rune
		case .String:  kind = .String
		case:          kind = .Imaginary
		}
		return syntax.Basic_Lit{kind, x.tok.text}
	case ^ast.Proc_Lit:
		refuse(g, n, len(x.where_clauses) > 0, "a `where` clause")
		refuse(g, n, x.tags != {}, "a procedure directive")
		return syntax.Proc_Lit{add(g, x.type), add(g, x.body)}
	case ^ast.Comp_Lit:
		refuse(g, n, x.tag != nil, "a directive on a literal")
		return syntax.Comp_Lit{add(g, x.type), add_list(g, x.elems)}
	case ^ast.Unary_Expr:
		op := op_of(x.op.kind)
		if op == .None { return syntax.Unsupported{"this operator"} }
		return syntax.Unary_Expr{op, add(g, x.expr)}
	case ^ast.Binary_Expr:
		op := op_of(x.op.kind)
		if op == .None { return syntax.Unsupported{"this operator"} }
		b := syntax.Binary_Expr{op, add(g, x.left), add(g, x.right)}
		return b if b.left != 0 && b.right != 0 else syntax.Bad_Expr{}
	case ^ast.Or_Return_Expr:                     return syntax.Unsupported{"`or_return`"}
	case ^ast.Or_Branch_Expr:                     return syntax.Unsupported{"`or_break` and `or_continue`"}
	case ^ast.Auto_Cast:                          return syntax.Unsupported{"`auto_cast`"}
	case ^ast.Basic_Directive, ^ast.Tag_Expr:     return syntax.Unsupported{"this directive"}
	case ^ast.Implicit:                           return syntax.Unsupported{"`context`"}
	case ^ast.Proc_Group:                         return syntax.Unsupported{"procedure groups"}
	case ^ast.Ellipsis:                           return syntax.Unsupported_Type{"variadic parameters"}
	case ^ast.Matrix_Index_Expr, ^ast.Selector_Call_Expr: return syntax.Unsupported{"this expression"}

	// Types.
	case ^ast.Typeid_Type:
		refuse(g, n, x.specialization != nil, "a specialized `typeid`")
		return syntax.Typeid_Type{}
	case ^ast.Helper_Type:        return syntax.Helper_Type{add(g, x.type)}
	case ^ast.Distinct_Type:      return syntax.Distinct_Type{add(g, x.type)}
	case ^ast.Poly_Type:          return syntax.Poly_Type{x.type.name, add(g, x.specialization)}
	case ^ast.Multi_Pointer_Type: return syntax.Multi_Pointer_Type{add(g, x.elem)}
	case ^ast.Pointer_Type:
		if x.tag != nil { return syntax.Unsupported_Type{"tagged pointer types"} }
		return syntax.Pointer_Type{add(g, x.elem)}
	case ^ast.Array_Type:
		if x.tag != nil { return syntax.Unsupported_Type{"tagged array types"} }
		return syntax.Array_Type{add(g, x.len), add(g, x.elem)}
	case ^ast.Dynamic_Array_Type:
		if x.tag != nil { return syntax.Unsupported_Type{"tagged array types"} }
		return syntax.Dynamic_Array_Type{add(g, x.elem)}
	case ^ast.Proc_Type:
		refuse(g, n, x.diverging, "the result type `!`")
		refuse(g, n, x.tags != {}, "a procedure directive")
		convention, _ := x.calling_convention.(string)
		return syntax.Proc_Type{convention, add_fields(g, x.params), add_fields(g, x.results), x.generic}
	case ^ast.Struct_Type:
		refuse(g, n, x.is_raw_union || x.is_packed || x.align != nil || x.min_field_align != nil || x.max_field_align != nil, "struct layout directives")
		refuse(g, n, x.is_no_copy || x.is_all_or_none || x.is_simple, "a struct directive")
		refuse(g, n, len(x.where_clauses) > 0, "a `where` clause")
		return syntax.Struct_Type{add_fields(g, x.poly_params), add_fields(g, x.fields), x.poly_params != nil}
	case ^ast.Union_Type:
		refuse(g, n, x.poly_params != nil || x.align != nil || x.kind == .shared_nil || len(x.where_clauses) > 0, "this kind of union")
		return syntax.Union_Type{add_list(g, x.variants), x.kind == .no_nil}
	case ^ast.Enum_Type:          return syntax.Enum_Type{add(g, x.base_type), add_list(g, x.fields)}
	case ^ast.Map_Type:           return syntax.Unsupported_Type{"`map`"}
	case ^ast.Bit_Set_Type:       return syntax.Unsupported_Type{"`bit_set`"}
	case ^ast.Matrix_Type:        return syntax.Unsupported_Type{"`matrix`"}
	case ^ast.Bit_Field_Type, ^ast.Bit_Field_Field: return syntax.Unsupported_Type{"`bit_field`"}
	case ^ast.Fixed_Capacity_Dynamic_Array_Type:    return syntax.Unsupported_Type{"fixed-capacity dynamic arrays"}
	case ^ast.Relative_Type:      return syntax.Unsupported_Type{"relative pointers"}
	case ^ast.Field:
		refuse(g, n, .Using in x.flags || .Subtype in x.flags, "`using` fields")
		refuse(g, n, .Ellipsis in x.flags || .C_Vararg in x.flags, "variadic parameters")
		KNOWN :: ast.Field_Flags{.Using, .Subtype, .Ellipsis, .C_Vararg, .Results, .Tags, .Default_Parameters, .Typeid_Token}
		refuse(g, n, x.flags - KNOWN != {}, "a parameter directive")
		return syntax.Field{add_list(g, x.names), add(g, x.type), add(g, x.default_value)}

	// Statements.
	case ^ast.Empty_Stmt:  return syntax.Empty_Stmt{}
	case ^ast.Expr_Stmt:   return syntax.Expr_Stmt{add(g, x.expr)}
	case ^ast.Return_Stmt: return syntax.Return_Stmt{add_list(g, x.results)}
	case ^ast.Defer_Stmt:  return syntax.Defer_Stmt{add(g, x.stmt)}
	case ^ast.When_Stmt:   return syntax.When_Stmt{add(g, x.cond), add(g, x.body), add(g, x.else_stmt)}
	case ^ast.Case_Clause: return syntax.Case_Clause{add_list(g, x.list), add_list(g, x.body)}
	case ^ast.Block_Stmt:  return syntax.Block_Stmt{add(g, x.label), x.open.offset, x.close.offset, add_list(g, x.stmts), x.uses_do}
	case ^ast.If_Stmt:     return syntax.If_Stmt{add(g, x.label), add(g, x.init), add(g, x.cond), add(g, x.body), add(g, x.else_stmt)}
	case ^ast.For_Stmt:
		refuse(g, n, len(x.unroll_args) > 0, "`#unroll`")
		return syntax.For_Stmt{add(g, x.label), add(g, x.init), add(g, x.cond), add(g, x.post), add(g, x.body)}
	case ^ast.Range_Stmt:
		refuse(g, n, x.unroll || x.reverse, "`#unroll` and `#reverse`")
		return syntax.Range_Stmt{add(g, x.label), add(g, x.init), add_list(g, x.vals), add(g, x.expr), add(g, x.body)}
	case ^ast.Switch_Stmt:      return syntax.Switch_Stmt{add(g, x.label), add(g, x.init), add(g, x.cond), add(g, x.body), x.partial}
	case ^ast.Type_Switch_Stmt: return syntax.Type_Switch_Stmt{add(g, x.label), add(g, x.tag), add(g, x.body), x.partial}
	case ^ast.Assign_Stmt:
		op := op_of(x.op.kind)
		if op == .None && x.op.kind != .Eq { return syntax.Unsupported{"this assignment"} }
		return syntax.Assign_Stmt{op, add_list(g, x.lhs), add_list(g, x.rhs)}
	case ^ast.Branch_Stmt:
		if x.tok.kind != .Break && x.tok.kind != .Continue { return syntax.Unsupported{"`fallthrough`"} }
		return syntax.Branch_Stmt{add(g, x.label), x.tok.kind == .Break}
	case ^ast.Tag_Stmt:   return syntax.Unsupported{fmt.aprintf("directive `#%s`", x.name)}
	case ^ast.Using_Stmt: return syntax.Unsupported{"`using`"}

	// Declarations.
	case ^ast.Value_Decl:
		refuse(g, n, x.is_using, "`using`")
		return syntax.Value_Decl{add_attributes(g, x.attributes[:]), add_list(g, x.names), add(g, x.type), add_list(g, x.values), x.is_mutable}
	case ^ast.Import_Decl:
		refuse(g, n, len(x.attributes) > 0, "attributes on imports")
		return syntax.Import_Decl{x.name.text, x.relpath.text, x.relpath.pos.offset}
	case ^ast.Foreign_Block_Decl:
		return syntax.Foreign_Block_Decl{add_attributes(g, x.attributes[:]), add(g, x.foreign_library), add(g, x.body)}
	case ^ast.Foreign_Import_Decl:
		refuse(g, n, len(x.attributes) > 0, "attributes on imports")
		return syntax.Foreign_Import_Decl{add(g, x.name), add_list(g, x.fullpaths)}

	case ^ast.Package, ^ast.File, ^ast.Comment_Group, ^ast.Package_Decl, ^ast.Attribute, ^ast.Field_List,
	     ^ast.Asm_Template, ^ast.Asm_Spec, ^ast.Asm_Register, ^ast.Asm_Clobber, ^ast.Asm_Label, ^ast.Asm_Label_Decl,
	     ^ast.Asm_Instruction, ^ast.Asm_Memory_Operand, ^ast.Asm_Register_Group, ^ast.Asm_Directive:
	}
	return syntax.Unsupported{"this syntax"}
}

// The operator of an expression, or the one inside a compound assignment.
@(private="file")
op_of :: proc(kind: tokenizer.Token_Kind) -> Op {
	#partial switch kind {
	case .Add, .Add_Eq:         return .Add
	case .Sub, .Sub_Eq:         return .Sub
	case .Mul, .Mul_Eq:         return .Mul
	case .Quo, .Quo_Eq:         return .Quo
	case .Mod, .Mod_Eq:         return .Mod
	case .Mod_Mod, .Mod_Mod_Eq: return .Mod_Mod
	case .And, .And_Eq:         return .And
	case .Or, .Or_Eq:           return .Or
	case .Xor, .Xor_Eq:         return .Xor
	case .And_Not, .And_Not_Eq: return .And_Not
	case .Shl, .Shl_Eq:         return .Shl
	case .Shr, .Shr_Eq:         return .Shr
	case .Cmp_And, .Cmp_And_Eq: return .Cmp_And
	case .Cmp_Or, .Cmp_Or_Eq:   return .Cmp_Or
	case .Cmp_Eq:     return .Cmp_Eq
	case .Not_Eq:     return .Not_Eq
	case .Lt:         return .Lt
	case .Gt:         return .Gt
	case .Lt_Eq:      return .Lt_Eq
	case .Gt_Eq:      return .Gt_Eq
	case .Not:        return .Not
	case .Question:   return .Question
	case .In:         return .In
	case .Not_In:     return .Not_In
	case .Range_Half: return .Range_Half
	case .Range_Full, .Ellipsis: return .Range_Full
	}
	return .None
}
