package frontend

import "diag"
import "syntax"

// `frontend` is `diag`'s only importer, so it re-exports what its own parent needs.
Span         :: diag.Span
Sink         :: diag.Sink
Diagnostic   :: diag.Diagnostic
Diag_Id      :: diag.Diag_Id
add_source   :: diag.add_source
error        :: diag.error
label        :: diag.label
help         :: diag.help
note         :: diag.note
absorb       :: diag.absorb
error_count  :: diag.error_count
render_all   :: diag.render_all
locate       :: diag.locate
display_path :: diag.display_path

// The syntax tree.
Node_Id, List, Data, Op, op_text :: syntax.Node_Id, syntax.List, syntax.Data, syntax.Op, syntax.op_text
Unsupported, Unsupported_Type    :: syntax.Unsupported, syntax.Unsupported_Type
Bad_Expr, Ident, Undef, Basic_Lit, Load_Expr :: syntax.Bad_Expr, syntax.Ident, syntax.Undef, syntax.Basic_Lit, syntax.Load_Expr
Proc_Lit, Comp_Lit, Unary_Expr, Binary_Expr  :: syntax.Proc_Lit, syntax.Comp_Lit, syntax.Unary_Expr, syntax.Binary_Expr
Paren_Expr, Selector_Expr :: syntax.Paren_Expr, syntax.Selector_Expr
Implicit_Selector_Expr, Index_Expr, Deref_Expr, Slice_Expr :: syntax.Implicit_Selector_Expr, syntax.Index_Expr, syntax.Deref_Expr, syntax.Slice_Expr
Call_Expr, Field_Value, Ternary_If_Expr         :: syntax.Call_Expr, syntax.Field_Value, syntax.Ternary_If_Expr
Ternary_When_Expr, Or_Else_Expr, Or_Return_Expr :: syntax.Ternary_When_Expr, syntax.Or_Else_Expr, syntax.Or_Return_Expr
Type_Assertion, Type_Cast :: syntax.Type_Assertion, syntax.Type_Cast
Typeid_Type, Distinct_Type, Helper_Type, Poly_Type      :: syntax.Typeid_Type, syntax.Distinct_Type, syntax.Helper_Type, syntax.Poly_Type
Proc_Type, Pointer_Type, Multi_Pointer_Type, Array_Type :: syntax.Proc_Type, syntax.Pointer_Type, syntax.Multi_Pointer_Type, syntax.Array_Type
Map_Type :: syntax.Map_Type
Dynamic_Array_Type, Struct_Type, Union_Type, Enum_Type :: syntax.Dynamic_Array_Type, syntax.Struct_Type, syntax.Union_Type, syntax.Enum_Type
Field :: syntax.Field
Empty_Stmt, Expr_Stmt, Assign_Stmt, Block_Stmt :: syntax.Empty_Stmt, syntax.Expr_Stmt, syntax.Assign_Stmt, syntax.Block_Stmt
If_Stmt, When_Stmt, Return_Stmt, Defer_Stmt    :: syntax.If_Stmt, syntax.When_Stmt, syntax.Return_Stmt, syntax.Defer_Stmt
For_Stmt :: syntax.For_Stmt
Range_Stmt, Case_Clause, Switch_Stmt, Type_Switch_Stmt :: syntax.Range_Stmt, syntax.Case_Clause, syntax.Switch_Stmt, syntax.Type_Switch_Stmt
Branch_Stmt :: syntax.Branch_Stmt
Value_Decl, Import_Decl, Foreign_Block_Decl, Foreign_Import_Decl :: syntax.Value_Decl, syntax.Import_Decl, syntax.Foreign_Block_Decl, syntax.Foreign_Import_Decl
