package sema

import "tree"

Op      :: tree.Op
op_text :: tree.op_text

Expr_Kind :: enum {
	Invalid,
	Const_Int, Const_Float, Const_Bool, Const_String,
	Zero, // the zero value of `type`
	Local, Global, Proc,
	Field,         // a.fields[index]
	Index,         // a[b]
	Slice,         // a[b:c]
	Deref,         // a^
	Address,       // &a, unsafe only
	Unary, Binary, // op, a, b; `&&` and `||` short-circuit
	Cast, Transmute,
	Call, // direct when a.kind == .Proc
	Builtin,
	Aggregate, // struct, tuple, array, slice and dynamic array literals; nil list entries are zero
	Wrap,      // value a as variant `index` of a union
	Assert,    // a.(variants[index]) as (T, bool)
	Unwrap,    // a.?, panics on nil
	Ternary,   // b if a else c
	Or_Else,   // a yields (T, bool)
	Lookup,    // a[b] of a map as (V, bool)
	Or_Return, // a goes into `local`, if `flag` only once b failed; then c if b holds, and otherwise the statements `list`, which return
}

Builtin :: enum {
	None, Len, Cap, Append, Pop, Clear, Clone, Make, New, Delete, Free, Raw_Data,
	Print, Text, Print_To, To_String, Clamp, Assert, Panic, Exit, Spawn, Join, Min, Max, Abs,
	Contains, Delete_Key, Map_Set,
}

// The part of a format verb between `%` and its letter.
Format :: struct {
	width:     int,
	precision: int,  // -1 if not given
	zero:      bool, // pad with zeros
	left:      bool, // pad on the right
}

Arg :: struct {
	expr:   Expr_Id,
	mode:   Mode, // how the callee receives it; .None means `in` was left implicit
	verb:   u8,   // Print: the format verb, or 0
	format: Format,
	span:   Span,
}

// An index into `Checker.exprs`. Zero is "no expression".
Expr_Id :: distinct u32

// Plain data: the checker hands expressions around by value, and `keep` gives one a place in the
// table once another one is to refer to it. Nothing there changes any more.
Expr :: struct {
	kind:    Expr_Kind,
	type:    Type_Id,
	span:    Span,
	a, b, c: Expr_Id,
	list:    List, // of `Checker.links`; Or_Return: of `Checker.stmts`
	args:    List, // of `Checker.args`
	op:      Op,
	index:   int,
	keys:    List, // Aggregate of a map: of `Checker.links`; `list` has the values
	order:   List, // Call, Aggregate: the numbers of `args` or `list` in the order to evaluate them; of `Checker.numbers`, none if as they stand
	int_val: Wide,
	flt_val: f64,
	ratio:   Ratio_Id, // Const_Float without a type: its exact value; Const_Int: the same if it is a large one
	str_val: string,
	flag:    bool, // Const_Bool: value; Print: stderr; Slice: exclusive; Or_Return: b looks at a where it is
	spaced:  bool, // Print: separate the arguments with spaces
	local:   Local_Id,
	global:  Entity_Id,
	inst:    Inst_Id,
	builtin: Builtin,
}

Ref_Kind :: enum { None, Shared, Mut }

Local_Id :: distinct u32 // of `Checker.locals`; zero is none

Local :: struct {
	name:    string,
	type:    Type_Id,
	span:    Span,
	ref:     Ref_Kind, // the local is a borrow of a place of this type
	mutable: bool,
	why_not: string, // why it is immutable
	mode:    Mode,   // of a parameter
}

Stmt_Kind :: enum {
	Expr, Let, Assign, Op_Assign, Block, If, For, For_Range, For_Each, For_Map, Switch, Type_Switch, Return, Break, Continue, Defer,
}

Case :: struct {
	span:       Span,
	values:     List, // of `Checker.case_values`
	variants:   List, // type switch; of `Checker.numbers`; -1 is nil
	binding:    Local_Id,
	is_default: bool,
	body:       List, // of `Checker.stmts`
}

Case_Value :: struct {
	lo, hi:    Expr_Id, // hi is zero for a single value
	inclusive: bool,
}

// Lists of statements are of `Checker.stmts`, lists of expressions of `Checker.links`.
Stmt :: struct {
	kind:       Stmt_Kind,
	node:       Node_Id, // of a statement that can be left
	span:       Span,
	end:        Span,     // closing brace, where the scope's owners are dropped
	local:      Local_Id, // Let, loop element
	index:      Local_Id, // loop index, or the value of a map's entry
	x, y:       Expr_Id,
	lhs, rhs:   List,
	op:         Op,
	init:       List, // Assign: takes the values from a call that returns several, once the targets are known
	post:       List,
	body:       List,
	els:        List,
	cases:      List,    // of `Checker.cases`
	target:     Node_Id, // Break, Continue: the `node` they leave or go on with
	exhaustive: bool,
	inclusive:  bool, // For_Range
}

Defaults :: enum { Unchecked, Checked, Bad }

Inst_Id :: distinct u32 // of `Checker.insts`; zero is none

Proc_Inst :: struct {
	entity:     Entity_Id,
	pkg:        Package_Id,
	name:       string,
	cname:      string,
	type:       Type_Id,
	env:        List, // of `Checker.bindings`
	lit:        tree.Proc_Lit,
	outer:      Ctx,
	params:     List, // of `Checker.variables`
	results:    List, // named results, likewise
	body:       List, // of `Checker.stmts`
	span:       Span,
	end:        Span,
	is_foreign: bool,
	link_name:  string,
	vendored:   bool,
	c_source:   int,  // of a vendored procedure: index of the file defining it, or -1
	generic:    bool, // or declared in one that is
	depth:      int,  // of nested generic instantiations that led here
	checked:    bool,
	left_out:   bool,             // not checked, as a package that needs it has too many
	defaults:   Defaults,         // the parameters' default values
	deps:       [dynamic]Inst_Id, // generic instances the body uses
}
