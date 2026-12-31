package tree

import "frontend"

Span         :: frontend.Span
Sink         :: frontend.Sink
Diagnostic   :: frontend.Diagnostic
Diag_Id      :: frontend.Diag_Id
add_source   :: frontend.add_source
error        :: frontend.error
label        :: frontend.label
help         :: frontend.help
note         :: frontend.note
error_count  :: frontend.error_count
render_all   :: frontend.render_all
locate       :: frontend.locate
display_path :: frontend.display_path

File         :: frontend.File
Mode         :: frontend.Mode
Annotation   :: frontend.Annotation

node_span :: proc(file: ^File, n: Node_Id) -> Span { return frontend.node_span(file^, n) }
name_of   :: proc(file: ^File, n: Node_Id) -> string { return frontend.name_of(file^, n) }
data      :: proc(file: ^File, n: Node_Id) -> Data { return frontend.data(file^, n) }
nodes     :: proc(file: ^File, l: List) -> []Node_Id { return frontend.nodes(file^, l) }
mode_at   :: proc(file: ^File, n: Node_Id) -> (Annotation, bool) { return frontend.mode_at(file^, n) }

Node_Id, List, Data, Op, op_text :: frontend.Node_Id, frontend.List, frontend.Data, frontend.Op, frontend.op_text
Unsupported, Unsupported_Type :: frontend.Unsupported, frontend.Unsupported_Type
Bad_Expr, Ident, Undef, Basic_Lit :: frontend.Bad_Expr, frontend.Ident, frontend.Undef, frontend.Basic_Lit
Proc_Lit, Comp_Lit, Unary_Expr, Binary_Expr :: frontend.Proc_Lit, frontend.Comp_Lit, frontend.Unary_Expr, frontend.Binary_Expr
Paren_Expr, Selector_Expr :: frontend.Paren_Expr, frontend.Selector_Expr
Implicit_Selector_Expr, Index_Expr, Deref_Expr, Slice_Expr :: frontend.Implicit_Selector_Expr, frontend.Index_Expr, frontend.Deref_Expr, frontend.Slice_Expr
Call_Expr, Field_Value, Ternary_If_Expr :: frontend.Call_Expr, frontend.Field_Value, frontend.Ternary_If_Expr
Ternary_When_Expr, Or_Else_Expr, Type_Assertion, Type_Cast :: frontend.Ternary_When_Expr, frontend.Or_Else_Expr, frontend.Type_Assertion, frontend.Type_Cast
Typeid_Type, Distinct_Type, Helper_Type, Poly_Type :: frontend.Typeid_Type, frontend.Distinct_Type, frontend.Helper_Type, frontend.Poly_Type
Proc_Type, Pointer_Type, Multi_Pointer_Type, Array_Type :: frontend.Proc_Type, frontend.Pointer_Type, frontend.Multi_Pointer_Type, frontend.Array_Type
Map_Type :: frontend.Map_Type
Dynamic_Array_Type, Struct_Type, Union_Type, Enum_Type :: frontend.Dynamic_Array_Type, frontend.Struct_Type, frontend.Union_Type, frontend.Enum_Type
Field :: frontend.Field
Empty_Stmt, Expr_Stmt, Assign_Stmt, Block_Stmt :: frontend.Empty_Stmt, frontend.Expr_Stmt, frontend.Assign_Stmt, frontend.Block_Stmt
If_Stmt, When_Stmt, Return_Stmt, Defer_Stmt :: frontend.If_Stmt, frontend.When_Stmt, frontend.Return_Stmt, frontend.Defer_Stmt
For_Stmt :: frontend.For_Stmt
Range_Stmt, Case_Clause, Switch_Stmt, Type_Switch_Stmt :: frontend.Range_Stmt, frontend.Case_Clause, frontend.Switch_Stmt, frontend.Type_Switch_Stmt
Branch_Stmt :: frontend.Branch_Stmt
Value_Decl, Import_Decl, Foreign_Block_Decl, Foreign_Import_Decl :: frontend.Value_Decl, frontend.Import_Decl, frontend.Foreign_Block_Decl, frontend.Foreign_Import_Decl
