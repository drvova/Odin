// The compiler's own syntax tree: one flat array of nodes per file. Nodes refer to each other by
// index, so a tree is an ordinary value that owns everything in it, without a pointer to prove valid.
//
// Named after the declarations of `core:odin/ast` that the parts are made from, but it depends on
// nothing: only `frontend/ingest.odin` knows both.
package syntax

// An index into `Tree.nodes`. Zero, the first node, stands for "not there".
Node_Id :: distinct u32

// Consecutive entries of `Tree.links`.
List :: struct { first, count: u32 }

Node :: struct {
	start, end: int, // byte offsets
	data:       Data,
}

Tree :: struct {
	nodes:   [dynamic]Node,
	links:   [dynamic]Node_Id,
	decls:   List,
	imports: List, // every Import_Decl, wherever it stands
}

// Source that parses, but that Safe Odin has no meaning for, keeps its description for the
// message; anything that would change a program's meaning unnoticed is reported by `ingest`.
Data :: union {
	Unsupported, Unsupported_Type,

	Bad_Expr, Ident, Undef, Basic_Lit, Load_Expr, Proc_Lit, Comp_Lit, Unary_Expr, Binary_Expr, Paren_Expr, Selector_Expr,
	Implicit_Selector_Expr, Index_Expr, Deref_Expr, Slice_Expr, Call_Expr, Field_Value, Ternary_If_Expr,
	Ternary_When_Expr, Or_Else_Expr, Type_Assertion, Type_Cast,

	Typeid_Type, Distinct_Type, Helper_Type, Poly_Type, Proc_Type, Pointer_Type, Multi_Pointer_Type, Array_Type,
	Dynamic_Array_Type, Map_Type, Struct_Type, Union_Type, Enum_Type, Field,

	Empty_Stmt, Expr_Stmt, Assign_Stmt, Block_Stmt, If_Stmt, When_Stmt, Return_Stmt, Defer_Stmt, For_Stmt,
	Range_Stmt, Case_Clause, Switch_Stmt, Type_Switch_Stmt, Branch_Stmt,

	Value_Decl, Import_Decl, Foreign_Block_Decl, Foreign_Import_Decl,
}

Op :: enum u8 {
	None, // of an assignment: the plain one
	Add, Sub, Mul, Quo, Mod, Mod_Mod, And, Or, Xor, And_Not, Shl, Shr, Cmp_And, Cmp_Or,
	Cmp_Eq, Not_Eq, Lt, Gt, Lt_Eq, Gt_Eq,
	Not, Question, In, Not_In, Range_Half, Range_Full,
}

op_text :: proc(op: Op) -> string {
	switch op {
	case .Add:        return "+"
	case .Sub:        return "-"
	case .Mul:        return "*"
	case .Quo:        return "/"
	case .Mod:        return "%"
	case .Mod_Mod:    return "%%"
	case .And:        return "&"
	case .Or:         return "|"
	case .Xor:        return "~"
	case .And_Not:    return "&~"
	case .Shl:        return "<<"
	case .Shr:        return ">>"
	case .Cmp_And:    return "&&"
	case .Cmp_Or:     return "||"
	case .Cmp_Eq:     return "=="
	case .Not_Eq:     return "!="
	case .Lt:         return "<"
	case .Gt:         return ">"
	case .Lt_Eq:      return "<="
	case .Gt_Eq:      return ">="
	case .Not:        return "!"
	case .Question:   return "?"
	case .In:         return "in"
	case .Not_In:     return "not_in"
	case .Range_Half: return "..<"
	case .Range_Full: return "..="
	case .None:       return "="
	}
	return ""
}

Unsupported      :: struct { what: string }
Unsupported_Type :: struct { what: string }

// Expressions.
Literal_Kind :: enum u8 { Integer, Float, Rune, String, Imaginary }

Bad_Expr               :: struct {}
Ident                  :: struct { name: string }
Undef                  :: struct {}
Basic_Lit              :: struct { kind: Literal_Kind, text: string }
Load_Expr              :: struct { path: Node_Id, text: string } // `#load(path, string)`; whoever knows the package reads the text
Proc_Lit               :: struct { type, body: Node_Id } // no body: a foreign procedure
Comp_Lit               :: struct { type: Node_Id, elems: List }
Unary_Expr             :: struct { op: Op, expr: Node_Id } // no operand: the `?` of `[?]T` and `x.?`
Binary_Expr            :: struct { op: Op, left, right: Node_Id }
Paren_Expr             :: struct { expr: Node_Id }
Selector_Expr          :: struct { expr, field: Node_Id }
Implicit_Selector_Expr :: struct { field: Node_Id }
Index_Expr             :: struct { expr, index: Node_Id }
Deref_Expr             :: struct { expr: Node_Id }
Slice_Expr             :: struct { expr, low, high: Node_Id }
Call_Expr              :: struct { expr: Node_Id, args: List, spread: bool }
Field_Value            :: struct { field, value: Node_Id }
Ternary_If_Expr        :: struct { x, cond, y: Node_Id }
Ternary_When_Expr      :: struct { x, cond, y: Node_Id }
Or_Else_Expr           :: struct { x, y: Node_Id }
Type_Assertion         :: struct { expr, type: Node_Id }
Type_Cast              :: struct { type, expr: Node_Id, is_transmute: bool }

// Types.
Typeid_Type            :: struct {}
Distinct_Type          :: struct { type: Node_Id }
Helper_Type            :: struct { type: Node_Id }
Poly_Type              :: struct { name: string, specialization: Node_Id }
Proc_Type              :: struct { convention: string, params, results: List, generic: bool } // lists of Field
Pointer_Type           :: struct { elem: Node_Id }
Multi_Pointer_Type     :: struct { elem: Node_Id }
Array_Type             :: struct { len, elem: Node_Id } // no length: a slice
Dynamic_Array_Type     :: struct { elem: Node_Id }
Map_Type               :: struct { key, value: Node_Id }
Struct_Type            :: struct { poly_params, fields: List, generic: bool } // lists of Field
Union_Type             :: struct { variants: List, no_nil: bool }
Enum_Type              :: struct { base_type: Node_Id, fields: List }
Field                  :: struct { names: List, type, default_value: Node_Id }

// Statements.
Empty_Stmt             :: struct {}
Expr_Stmt              :: struct { expr: Node_Id }
Assign_Stmt            :: struct { op: Op, lhs, rhs: List }
Block_Stmt             :: struct { label: Node_Id, open, close: int, stmts: List, uses_do: bool }
If_Stmt                :: struct { label, init, cond, body, else_stmt: Node_Id }
When_Stmt              :: struct { cond, body, else_stmt: Node_Id }
Return_Stmt            :: struct { results: List }
Defer_Stmt             :: struct { stmt: Node_Id }
For_Stmt               :: struct { label, init, cond, post, body: Node_Id }
Range_Stmt             :: struct { label, init: Node_Id, vals: List, expr, body: Node_Id }
Case_Clause            :: struct { list, body: List }
Switch_Stmt            :: struct { label, init, cond, body: Node_Id, partial: bool }
Type_Switch_Stmt       :: struct { label, tag, body: Node_Id, partial: bool }
Branch_Stmt            :: struct { label: Node_Id, is_break: bool }

// Declarations. The elements of all of a declaration's attributes stand in one list.
Value_Decl             :: struct { attributes, names: List, type: Node_Id, values: List, is_mutable: bool }
Import_Decl            :: struct { name, path: string, path_start: int } // the path with its quotes
Foreign_Block_Decl     :: struct { attributes: List, library, body: Node_Id }
Foreign_Import_Decl    :: struct { name: Node_Id, paths: List }

// A tree with nothing in it but the node that stands for "not there".
make_tree :: proc() -> Tree {
	t: Tree
	append(inout t.nodes, Node{data = Bad_Expr{}})
	return t
}
